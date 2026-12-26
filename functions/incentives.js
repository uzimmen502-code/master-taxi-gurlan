/**
 * РАҒБАТ ДАСТУРЛАРИ — ягона тизим (эга қарори 2026-11-02).
 *
 * Аёллар (15–60) — AVA дўкони учун 100 000; машинаси бор ҳар ким — авто туркумлари учун 200 000.
 * Админ ҳар дастурни ёқади/ўчиради, миқдор, туркум тақсимоти, буюртмада улуш чегараси, муддат,
 * бюджет ва босқични (off → internal → pilot → public) белгилайди.
 *
 * ПУЛ МОДЕЛИ (эга 2026-11-02: «фойдаланувчига пул бўлиб кўринсин, тизим бонус сифатида қайд қилсин»;
 * «Хавфсизроқ ечим — маъқул»): рағбат `users.bonusBalance`га ҚЎШИЛМАЙДИ — алоҳида
 * `users.incentiveBalance` (фаол грантлар қолдиқлари йиғиндиси). Илова иккаласини битта сумма қилиб
 * кўрсатади. Ҳамёндан пул камайтирадиган 29 та мавжуд жой фақат `bonusBalance`/ledger'ни кўради —
 * рағбатни ечиб, ўтказиб ёки бошқа хизматга сарфлаб бўлмайди. Сарфлаш — фақат AVA дўкони буюртмаси
 * (2-босқич).
 *
 * Коллекциялар (ҳаммаси client-write ЁПИҚ):
 *   incentive_programs/{programId}          — дастур созламаси + counters (сервер)
 *   incentive_grants/{programId}_{uid}      — бир одамга бир дастурдан БИР грант (детерминистик ID)
 *   incentive_ledger/{type}_{grantId}[...]  — ўзгармас журнал (grant/expire/revoke/spend/refund)
 *   incentive_budget_days/{programId}_{YYYYMMDD} — кунлик бюджет ҳисоби (Тошкент куни)
 *   incentive_profiles/{uid}                — МУҲРЛАНГАН жинс ва туғилган сана (эга 2026-11-03: жинс бир
 *                                             марта, ўзгариш — админ тасдиғи билан). Биринчи марта қиймат
 *                                             пайдо бўлганда ёзилади; шартлар ШУ бўйича текширилади —
 *                                             иловани қайта ўрнатиб «аёл» деб танлаш бонус бермайди.
 *
 * Пул — бутун сўм (8-банд). Логда телефон рақам тўлиқ чиқмайди (40-банд).
 *
 * Диагностика кодлари: PHONE_REQUIRED, PROGRAM_INVALID, PROGRAM_OFF, NOT_IN_STAGE, NOT_STARTED, ENDED,
 * NOT_NEW_USER, GENDER_MISMATCH, AGE_UNKNOWN, AGE_OUT_OF_RANGE, CAR_PROFILE_REQUIRED, BUDGET_EXHAUSTED,
 * DAILY_BUDGET_EXHAUSTED, REGION_BUDGET_EXHAUSTED, GRANT_NOT_FOUND, PROGRAM_SPECIAL, PROGRAM_KEY_TAKEN, VALIDATION_<field>.
 */
'use strict';
const fnCaps = require('./function_caps'); // maxInstances чегаралари (эга 2026-12-06)

const PROGRAMS = 'incentive_programs';
const GRANTS = 'incentive_grants';
const LEDGER = 'incentive_ledger';
const DAYS = 'incentive_budget_days';
const PROFILES = 'incentive_profiles';
const FROZEN_GENDERS = Object.freeze(['male', 'female']);

const STAGES = Object.freeze(['off', 'internal', 'pilot', 'public']);
const GENDERS = Object.freeze(['female', 'male', 'any']);
const ADMIN_ROLES = Object.freeze(['admin', 'superadmin']);
const KEY_RE = /^[a-z0-9_]{2,40}$/;
const CATEGORY_RE = /^[a-z0-9_]{2,30}$/;
const ID_RE = /^[A-Za-z0-9_-]{2,60}$/;
const UID_RE = /^\d{9,15}$/;
const MAX_AMOUNT = 10000000;
const TASHKENT_OFFSET_MS = 5 * 3600 * 1000;

/**
 * Махсус дастурлар (эга 2026-11-28): ЯГОНА ёзиш йўли — ўз модули (holiday.js relatives_birthdays,
 * family_links.js spouse_link/relative_link, car_insurance.js car_insurance_bonus — stage доим 'off').
 * Умумий adminUpsertIncentiveProgram / adminSetIncentiveStage уларга ТЕГМАЙДИ: ҳужжатда `kind` бўлса ёки
 * ID шу рўйхатда бўлса — PROGRAM_SPECIAL.
 */
const SPECIAL_PROGRAM_IDS = Object.freeze(['relatives_birthdays', 'spouse_link', 'relative_link', 'car_insurance_bonus', 'ava_family_bonus', 'ava_invite_bonus']);
/** «AVA оилавий бонус» конфиги (family_bonus.js) — таклиф/claim қилинмайди (сервер ўзи беради). */
const FAMILY_BONUS_ID = 'ava_family_bonus';
/** Аёллар 100 000 (эски рўйхат бонуси) — оилавий рўйхат бонуси (ava_reg) билан бир кишига фақат биттаси (L10). */
const WOMEN_WELCOME_ID = 'women_100k';
/** «Таклиф бонуси» конфиги (invite_bonus.js, эга 2026-12-26) — грантни фақат сервер беради (claimInvite). */
const INVITE_BONUS_ID = 'ava_invite_bonus';
/** Фойдаланувчига таклиф қилинмайдиган ва `claimIncentive` орқали олинмайдиган дастурлар (грант — ўз модулида). */
const SERVER_GRANTED_PROGRAM_IDS = Object.freeze([FAMILY_BONUS_ID, INVITE_BONUS_ID]);

/**
 * M2 (REVIEW_pre_C, 2026-12-25): оилавий бонус ҳисоблагичлари конфиг ҳужжатида ЭМАС — `incentive_program_counters/
 * ava_family_bonus_s{0..N-1}` shard'ларида (сервер, rules match йўқ = ёпиқ). Сабаб: конфиг ҳар `useIncentive` буюртма
 * транзакциясида ўқилади; ҳар грант/сарф уни ёзса — ~1 ёзув/с hotspot, байрам пикида ABORTED. Shard — грант id'сидан
 * (бир грантнинг сарф/қайтариш/куйиши бир shard'га). Бошқа (эски) дастурлар — аввалгидек ўз ҳужжатининг `counters`и.
 * Админ ўқиши — [readProgramCounters] (shard'лар + эски ҳужжат `counters` йиғиндиси).
 */
const PROGRAM_COUNTERS = 'incentive_program_counters';
const SHARDED_COUNTER_PROGRAMS = Object.freeze([FAMILY_BONUS_ID]);
const COUNTER_SHARDS = 16;
function counterShardOf(seed) {
  let h = 2166136261;
  for (const ch of String(seed || '')) h = Math.imul(h ^ ch.charCodeAt(0), 16777619) >>> 0;
  return h % COUNTER_SHARDS;
}
/** Дотли калитлар ({ 'car.claimedCount': n }) → ичма-ич объект ({ car: { claimedCount: inc(n) } }) — set merge учун. */
function nestIncrements(incs, FieldValue) {
  const out = {};
  for (const [path, n] of Object.entries(incs)) {
    const parts = path.split('.');
    let o = out;
    for (const k of parts.slice(0, -1)) o = (o[k] = o[k] || {});
    o[parts[parts.length - 1]] = FieldValue.increment(n);
  }
  return out;
}
/**
 * Кунлик ҳисоблагич (эга 2026-12-25 «рўйхат ва ҳисоботлар»): `incentive_program_counters/{programId}_d{YYYYMMDD}_s{shard}`
 * (Тошкент куни; shard — асосий ҳисоблагич билан бир хил, hotspot йўқ). Фақат SHARDED дастурлар. Сервер-only (rules match
 * йўқ = ёпиқ). [readProgramCounters] бу ҳужжатларни ЎҚИМАЙДИ (id бўйича getAll) — умумий сонлар икки марта саналмайди.
 */
function dayCounterDocId(programId, dayKey, shard) {
  return `${programId}_d${dayKey}_s${shard}`;
}
/**
 * Дастур ҳисоблагичини ошириш (транзакция ичида, ЁЗИШ босқичи; ўқиш йўқ). [incs] — { 'spentAmount': n, 'car.grantedCount': 1 }.
 * [extra] — фақат эски (ҳужжат) йўлида қўшимча майдонлар (масалан updatedAt) — аввалги хулқ ўзгармасин.
 * [dayIncs] — кунлик ҳужжатга ёзиладиганлар (берилмаса — [incs]нинг ўзи; `null` — кунлик ёзилмайди); [nowMs] — кун калити учун.
 */
function programCounterIncInTx(t, db, FieldValue, programId, incs, { seed = '', extra = null, nowMs = null, dayIncs = undefined } = {}) {
  const id = String(programId || '');
  if (!id) return;
  if (SHARDED_COUNTER_PROGRAMS.includes(id)) {
    const shard = counterShardOf(seed);
    t.set(db.collection(PROGRAM_COUNTERS).doc(`${id}_s${shard}`), {
      programId: id, shard, counters: nestIncrements(incs, FieldValue), updatedAt: FieldValue.serverTimestamp(),
    }, { merge: true });
    const perDay = dayIncs === undefined ? incs : dayIncs;
    if (perDay && Object.keys(perDay).length) {
      const day = tashkentDayKey(Number.isFinite(nowMs) ? nowMs : Date.now());
      t.set(db.collection(PROGRAM_COUNTERS).doc(dayCounterDocId(id, day, shard)), {
        programId: id, scope: 'day', day, shard, counters: nestIncrements(perDay, FieldValue), updatedAt: FieldValue.serverTimestamp(),
      }, { merge: true });
    }
    return;
  }
  const upd = {};
  for (const [k, n] of Object.entries(incs)) upd[`counters.${k}`] = FieldValue.increment(n);
  t.update(db.collection(PROGRAMS).doc(id), { ...upd, ...(extra || {}) });
}
function addCounters(into, from) {
  for (const [k, v] of Object.entries(from || {})) {
    if (Number.isSafeInteger(v)) into[k] = (Number.isSafeInteger(into[k]) ? into[k] : 0) + v;
    else if (v && typeof v === 'object' && !Array.isArray(v)) addCounters((into[k] = into[k] && typeof into[k] === 'object' ? into[k] : {}), v);
  }
  return into;
}
/** Дастур ҳисоблагичлари: эски ҳужжат `counters` + shard'лар (фақат SHARDED дастурлар; N+1 ўқиш — админ экрани). */
async function readProgramCounters(db, programId, programDoc) {
  const id = String(programId || '');
  const base = addCounters({}, (programDoc && programDoc.counters) || {});
  if (!SHARDED_COUNTER_PROGRAMS.includes(id)) return base;
  const refs = Array.from({ length: COUNTER_SHARDS }, (_, i) => db.collection(PROGRAM_COUNTERS).doc(`${id}_s${i}`));
  for (const s of await db.getAll(...refs)) if (s.exists) addCounters(base, (s.data() || {}).counters || {});
  return base;
}

/**
 * Кунлик ҳисоблагичлар: [dayKeys] ('YYYYMMDD') → { day: counters } (shard'лар йиғиндиси; йўқ кун — {}). Ўқиш ЧЕКЛАНГАН:
 * кунлар × COUNTER_SHARDS та ҳужжат id бўйича (скан/сўров йўқ). Фақат SHARDED дастурлар.
 */
async function readProgramDayCounters(db, programId, dayKeys) {
  const id = String(programId || '');
  const out = {};
  const days = [...new Set(dayKeys || [])];
  for (const d of days) out[d] = {};
  if (!SHARDED_COUNTER_PROGRAMS.includes(id) || !days.length) return out;
  const refs = [];
  for (const d of days) for (let i = 0; i < COUNTER_SHARDS; i++) refs.push({ day: d, ref: db.collection(PROGRAM_COUNTERS).doc(dayCounterDocId(id, d, i)) });
  for (let i = 0; i < refs.length; i += 100) {
    const part = refs.slice(i, i + 100);
    const snaps = await db.getAll(...part.map((x) => x.ref));
    snaps.forEach((sn, j) => { if (sn.exists) addCounters(out[part[j].day], (sn.data() || {}).counters || {}); });
  }
  return out;
}

// ── Сарф тўхтаган кунлар грант муддатига ҚАЙТАРИЛАДИ (эга 2026-12-25: «тўхтатилган кунлар қайтарилсин») ──
// Мисол (эга): бонус 1-январда, 365 кун; сарф 1-мартда тўхтади, 1-апрелда давом этди (31 кун) → бонус 31 кун кеч куяди.
// Қоида: фақат [SPEND_PAUSE_PROGRAMS] грантлари; фақат грант ҳаётига тўғри келган қисм (тўхташ ўртасида берилган грант —
// яратилганидан кейинги қисми; амалдаги муддати ўтгандан кейин бошланган тўхташ — ҳеч нарса; бир нечта тўхташ қўшилади);
// ҳозир тўхтаб турган бўлса грант КУЙМАЙДИ (муддат сурилиб боради).
// Яхлитлаш — AVA_DECIDED (эга 2026-12-25: «ҳа, яхлитлансин»): ҳар бир тўхташ тўлиқ КУНларга ЮҚОРИГА (фойдаланувчи
// фойдасига) — шунда давом этгандан кейинги қолган муддат тўхташ пайтидагидан кам бўлмайди. Ягона жой: [ceilDaysMs].
// Оммавий янгилаш ЙЎҚ: оралиқлар дастур ҳужжатида (`spendPaused`, `spendPausedAtMs`, `spendPauses[{startMs,endMs}]` — фақат
// админ тугмаси ёзади), амалдаги муддат ЎҚИШ пайтида [effectiveExpiry] билан ҳисобланади — ЯГОНА ёрдамчи (сарф режаси,
// қайтариш, expiry sweep, фойдаланувчи/админ кўриниши). Грант ҳужжати фақат sweep кўрганда материаллашади: `expiresAt`
// сурилади, асл қиймат `expiresAtBase`да қолади; ҳисоб ДОИМ асл қийматдан — қайта ишласа ҳам икки марта қўшилмайди.
const DAY_MS = 86400000;
const SPEND_PAUSE_PROGRAMS = Object.freeze([FAMILY_BONUS_ID]);
/**
 * Оралиқлар рўйхати чегараси (конфиг ҳужжати ҳар буюртма транзакциясида ўқилади — кичик қолсин; 200 × ~40 байт ≈ 8 KB).
 * Тўлса — орасидаги бўшлиғи ЭНГ КИЧИК икки қўшни оралиқ бирлаштирилади (ўша бўшлиқ ҳам тўхтаган деб олинади — фойдаланувчи
 * фойдасига; error-лог `FAMILY_BONUS_SPEND_PAUSE_INTERVALS_MERGED`) — family_bonus.js adminSetFamilyBonusSpendPaused.
 */
const SPEND_PAUSE_INTERVALS_MAX = 200;
const ceilDaysMs = (ms) => Math.ceil(ms / DAY_MS) * DAY_MS;

/** Дастур ҳужжати → тўхташ ҳолати (соф). Майдонлар йўқ (эски ҳужжат) — тўхташ бўлмаган. */
function spendPauseOf(programDoc) {
  const d = programDoc || {};
  const intervals = (Array.isArray(d.spendPauses) ? d.spendPauses : [])
    .map((x) => ({ startMs: x && x.startMs, endMs: x && x.endMs }))
    .filter((x) => Number.isSafeInteger(x.startMs) && Number.isSafeInteger(x.endMs) && x.endMs > x.startMs)
    .sort((a, b) => a.startMs - b.startMs);
  const paused = d.spendPaused === true;
  return { paused, sinceMs: paused && Number.isSafeInteger(d.spendPausedAtMs) ? d.spendPausedAtMs : null, intervals };
}

/** Грант ҳужжати маълумоти → [effectiveExpiry] кириши (соф). */
function grantExpiryInput(x) {
  const g = x || {};
  return { programId: g.programId, expiresAtMs: toMs(g.expiresAt), expiresAtBaseMs: toMs(g.expiresAtBase), createdAtMs: toMs(g.createdAt) };
}

/**
 * АМАЛДАГИ муддат (соф, ЯГОНА ёрдамчи). g: { programId, expiresAtMs (сақланган), expiresAtBaseMs? (асл — материаллашган
 * бўлса), createdAtMs? }; pause — [spendPauseOf] натижаси. → { ms, baseMs, extraMs, frozen }.
 *  - бошқа дастур / тўхташ маълумоти йўқ → сақланган қиймат (аввалги хулқ айнан);
 *  - ёпилган оралиқлар (тартиб билан): оралиқ амалдаги муддатдан ОЛДИН бошланган бўлса, грант яратилганидан кейинги қисми
 *    тўлиқ кунларга юқорига яхлитланиб қўшилади; муддат ўтган лаҳзада (start == муддат) бошланган — қўшилмайди;
 *  - ҳозир тўхтаб турган ва тўхташ муддатдан олдин бошланган → `frozen` (куймайди), ms — шу пайтгача сурилган қиймат (> now).
 *  createdAtMs йўқ (эски/қўлда ёзилган ҳужжат) — 0 деб олинади (фойдаланувчи фойдасига).
 */
function effectiveExpiry(g, pause, nowMs) {
  const x = g || {};
  const stored = Number.isFinite(x.expiresAtMs) ? x.expiresAtMs : null;
  const base = Number.isFinite(x.expiresAtBaseMs) ? x.expiresAtBaseMs : stored;
  if (base == null || !pause || !SPEND_PAUSE_PROGRAMS.includes(String(x.programId || ''))) {
    return { ms: stored, baseMs: stored, extraMs: 0, frozen: false };
  }
  const created = Number.isFinite(x.createdAtMs) ? x.createdAtMs : 0;
  let ms = base;
  for (const iv of pause.intervals || []) {
    if (iv.startMs >= ms) break; // муддат ўтгандан кейин бошланган тўхташ — ҳеч нарса (кейингилари ҳам)
    const from = Math.max(iv.startMs, created);
    if (iv.endMs > from) ms += ceilDaysMs(iv.endMs - from);
  }
  let frozen = false;
  if (pause.paused) {
    const since = Number.isFinite(pause.sinceMs) ? pause.sinceMs : nowMs;
    if (since < ms) {
      frozen = true;
      const from = Math.max(since, created);
      if (nowMs > from) ms += ceilDaysMs(nowMs - from);
    }
  }
  return { ms, baseMs: base, extraMs: ms - base, frozen };
}
/** Грант шу лаҳзада яроқлими (муддати ўтмаган ёки тўхташ сабабли музлаган). */
function expiryAlive(eff, nowMs) {
  return !!eff && eff.ms != null && (eff.frozen || eff.ms > nowMs);
}

/** Транзакция ичида ёки ташқарида: [get] — `(ref) => t.get(ref)` ёки `(ref) => ref.get()`. → { programId: pause }. */
async function readSpendPauses(get, db, programIds) {
  const out = {};
  for (const id of [...new Set(programIds || [])].map((v) => String(v || '')).filter((v) => SPEND_PAUSE_PROGRAMS.includes(v))) {
    const s = await get(db.collection(PROGRAMS).doc(id));
    out[id] = spendPauseOf(s.exists ? s.data() : null);
  }
  return out;
}

/**
 * Фойдаланувчининг муддати тўхташга боғлиқ грантлари (фойдаланувчи `getMyIncentiveExpiry` ва админ қидируви учун ЯГОНА
 * йўл). [uidDocIds] — users ҳужжати id шакллари (998… ва эски 9 хонали). Ўқиш: ҳар id учун битта сўров + дастур ҳужжати.
 * → { paused: {programId: bool}, grants: [{grantId, programId, bonusKind, status, expiresAtMs, baseExpiresAtMs, extraDays, frozen}] }.
 */
async function readGrantExpiryView(db, uidDocIds, nowMs, { activeOnly = false } = {}) {
  const docs = [];
  for (const id of [...new Set(uidDocIds || [])].filter(Boolean)) {
    let q = db.collection(GRANTS).where('uid', '==', String(id));
    if (activeOnly) q = q.where('status', '==', 'active');
    for (const d of (await q.get()).docs) if (SPEND_PAUSE_PROGRAMS.includes(String((d.data() || {}).programId || ''))) docs.push(d);
  }
  const pauses = await readSpendPauses((ref) => ref.get(), db, docs.map((d) => d.data().programId));
  const paused = {};
  Object.entries(pauses).forEach(([k, v]) => { paused[k] = v.paused; });
  const grants = docs.map((d) => {
    const x = d.data() || {};
    const eff = effectiveExpiry(grantExpiryInput(x), pauses[x.programId], nowMs);
    return {
      grantId: d.id, programId: x.programId, bonusKind: x.bonusKind || '', status: x.status || '', expiresAtMs: eff.ms,
      baseExpiresAtMs: eff.baseMs, extraDays: Math.round(eff.extraMs / DAY_MS), frozen: eff.frozen && x.status === 'active',
    };
  });
  return { paused, grants };
}

// ── «AVA бонус» — вилоят бюджети (эга 2026-11-30: аёллар, машина эгалари, қариндош ва турмуш ўртоғи бонуслари битта
// «AVA бонус» дастурида; «битта вилоят учун 200 млрд сўм» — шу бонусларнинг ҲАММАСИ учун битта умумий бюджет).
// incentive_region_budgets/{regionId|_none} {budget?, granted, grantedCount} — ёзиш фақат CF (грант транзакцияси ичида).
// Вилояти йўқ фойдаланувчи — '_none' (ўз 200 млрд чегараси билан; эга: «бу саволни игнорироват қил» — PROPOSED сукут).
const REGION_BUDGETS = 'incentive_region_budgets';
const DEFAULT_REGION_BUDGET = 200000000000;
const MAX_REGION_BUDGET = 10000000000000;
const NO_REGION_KEY = '_none';
const REGION_KEY_RE = /^[a-z0-9_]{2,40}$/;

function regionKeyOf(userData) {
  const r = String((userData || {}).regionId || '').trim();
  return REGION_KEY_RE.test(r) ? r : NO_REGION_KEY;
}
/** Вилоят бюджети ҳолати (соф): ҳужжатда `budget` бўлмаса — сукут 200 млрд. */
function regionBudgetOf(data) {
  const d = data || {};
  return {
    budget: Number.isSafeInteger(d.budget) && d.budget > 0 ? d.budget : DEFAULT_REGION_BUDGET,
    granted: Number.isSafeInteger(d.granted) && d.granted > 0 ? d.granted : 0,
  };
}
function regionAllows(state, amount) {
  return state.granted + amount <= state.budget;
}
/** Транзакция ичида ЎҚИШ (барча t.get'лар ёзишдан олдин бўлиши шарт). */
async function readRegionBudgetInTx(t, db, userData) {
  const key = regionKeyOf(userData);
  const ref = db.collection(REGION_BUDGETS).doc(key);
  const snap = await t.get(ref);
  return { key, ref, ...regionBudgetOf(snap.exists ? snap.data() : null) };
}
function applyRegionGrantInTx(t, rb, amount, FieldValue) {
  t.set(rb.ref, {
    regionKey: rb.key, granted: FieldValue.increment(amount), grantedCount: FieldValue.increment(1),
    updatedAt: FieldValue.serverTimestamp(),
  }, { merge: true });
}

// Бир нечта туркумни бирга қоплайдиган бакет калити (эга 2026-11-30: машина бонуси «шина, мой, аккумулятор ва
// Супермаркет + саватча»): саралланган, такрорсиз туркумлар '+' билан, масалан `battery+oil+supermarket+tire`.
function isComboBucket(k) {
  const parts = String(k || '').split('+');
  if (parts.length < 2 || parts.length > 10) return false;
  if (!parts.every((p) => CATEGORY_RE.test(p))) return false;
  return parts.join('+') === [...new Set(parts)].sort().join('+');
}
function comboBucketOf(categories) {
  const list = [...new Set((categories || []).map((c) => String(c || '').trim()))].filter((c) => CATEGORY_RE.test(c)).sort();
  if (!list.length) return 'any';
  return list.length === 1 ? list[0] : list.join('+');
}

function isSpecialProgram(id, data) {
  const d = data || {};
  return SPECIAL_PROGRAM_IDS.includes(String(id || '')) || (d.kind != null && String(d.kind) !== '');
}

function vErr(field) {
  const e = new Error(`VALIDATION_${field}`);
  e.code = `VALIDATION_${field}`;
  return e;
}

function isInt(v, min, max) {
  return Number.isSafeInteger(v) && v >= min && v <= max;
}

function toMs(v) {
  if (v == null || v === '') return null;
  if (typeof v === 'number') return Number.isFinite(v) ? v : null;
  if (typeof v.toMillis === 'function') return v.toMillis();
  if (v instanceof Date) return v.getTime();
  if (typeof v === 'string') { const t = Date.parse(v); return Number.isFinite(t) ? t : null; }
  return null;
}

/** Тошкент куни калити: YYYYMMDD. */
function tashkentDayKey(ms) {
  const d = new Date(ms + TASHKENT_OFFSET_MS);
  const y = d.getUTCFullYear();
  const m = String(d.getUTCMonth() + 1).padStart(2, '0');
  const day = String(d.getUTCDate()).padStart(2, '0');
  return `${y}${m}${day}`;
}

/**
 * Туғилган сана: илова форматлари (`parseBirthDate`, formatters.dart): `YYYY-MM-DD` ёки `D.M.YYYY`.
 * Нотўғри сана — null.
 */
function parseBirthDate(raw) {
  const s = String(raw || '').trim();
  let y; let m; let d;
  let mt = /^(\d{4})-(\d{2})-(\d{2})$/.exec(s);
  if (mt) { y = +mt[1]; m = +mt[2]; d = +mt[3]; } else {
    mt = /^(\d{1,2})\.(\d{1,2})\.(\d{4})$/.exec(s);
    if (!mt) return null;
    d = +mt[1]; m = +mt[2]; y = +mt[3];
  }
  const dt = new Date(Date.UTC(y, m - 1, d));
  if (dt.getUTCFullYear() !== y || dt.getUTCMonth() !== m - 1 || dt.getUTCDate() !== d) return null;
  return { y, m, d };
}

/** Тўлиқ ёш (Тошкент куни бўйича). */
function ageAt(birth, nowMs) {
  const t = new Date(nowMs + TASHKENT_OFFSET_MS);
  const ty = t.getUTCFullYear(); const tm = t.getUTCMonth() + 1; const td = t.getUTCDate();
  let age = ty - birth.y;
  if (tm < birth.m || (tm === birth.m && td < birth.d)) age -= 1;
  return age;
}

/**
 * Муҳрлаш: ҳали муҳрланмаган ва фойдаланувчида тўғри қиймати бор майдонлар (соф функция).
 * → { gender?, birthDate? } — бўш объект: ёзиш керак эмас.
 */
function frozenPatch(user, frozen) {
  const u = user || {};
  const f = frozen || {};
  const patch = {};
  if (!FROZEN_GENDERS.includes(f.gender) && FROZEN_GENDERS.includes(u.gender)) patch.gender = u.gender;
  if (!parseBirthDate(f.birthDate) && parseBirthDate(u.birthDate)) patch.birthDate = String(u.birthDate).trim();
  return patch;
}

/** Шартлар учун фойдаланувчи: муҳрланган жинс/сана устун (соф функция). */
function withFrozen(user, frozen) {
  const f = frozen || {};
  const out = { ...(user || {}) };
  if (FROZEN_GENDERS.includes(f.gender)) out.gender = f.gender;
  if (parseBirthDate(f.birthDate)) out.birthDate = String(f.birthDate).trim();
  return out;
}

/** Машина профили — `claimCarProfileBonus` билан БИР ХИЛ қоида (эга: «ҳозирги ҳолат ўзгармасин»). */
function hasCarProfile(user) {
  const u = user || {};
  const seats = parseInt(String(u.carSeats ?? 0), 10) || 0;
  return String(u.carModel || '').trim() !== ''
    && String(u.carColor || '').trim() !== ''
    && String(u.carPlate || '').trim() !== ''
    && seats > 0;
}

/** Админ киритган дастурни текшириш ва тозалаш (соф функция). */
function validateProgram(input) {
  const p = input || {};
  const key = String(p.key || '').trim();
  if (!KEY_RE.test(key)) throw vErr('key');
  const title = {};
  for (const lang of ['uz_Cyrl', 'uz_Latn', 'ru']) {
    const t = String((p.title || {})[lang] || '').trim();
    if (t.length < 1 || t.length > 80) throw vErr(`title_${lang}`);
    title[lang] = t;
  }
  const stage = String(p.stage || 'off');
  if (!STAGES.includes(stage)) throw vErr('stage');
  const internalPhones = Array.isArray(p.internalPhones) ? p.internalPhones.map((x) => String(x).replace(/\D/g, '')) : [];
  if (internalPhones.length > 50 || internalPhones.some((x) => !UID_RE.test(x))) throw vErr('internalPhones');
  const pilotDistrictIds = Array.isArray(p.pilotDistrictIds) ? p.pilotDistrictIds.map((x) => String(x).trim()) : [];
  if (pilotDistrictIds.length > 50 || pilotDistrictIds.some((x) => !ID_RE.test(x))) throw vErr('pilotDistrictIds');

  const a = p.audience || {};
  const gender = String(a.gender || 'any');
  if (!GENDERS.includes(gender)) throw vErr('gender');
  const ageMin = a.ageMin == null ? 0 : a.ageMin;
  const ageMax = a.ageMax == null ? 120 : a.ageMax;
  if (!isInt(ageMin, 0, 120) || !isInt(ageMax, ageMin, 120)) throw vErr('age');
  const requireCar = a.requireCar === true;
  const newUsersSinceMs = toMs(a.newUsersSince);
  if (newUsersSinceMs == null) throw vErr('newUsersSince');

  const amount = p.amount;
  if (!isInt(amount, 1, MAX_AMOUNT)) throw vErr('amount');
  const buckets = Array.isArray(p.buckets) ? p.buckets : [];
  const seen = new Set();
  let sum = 0;
  const cleanBuckets = buckets.map((b) => {
    const category = String((b || {}).category || '').trim();
    const bAmount = (b || {}).amount;
    if (!(CATEGORY_RE.test(category) || isComboBucket(category)) || seen.has(category)) throw vErr('buckets');
    if (!isInt(bAmount, 1, MAX_AMOUNT)) throw vErr('buckets');
    seen.add(category);
    sum += bAmount;
    return { category, amount: bAmount };
  });
  if (cleanBuckets.length > 20) throw vErr('buckets');
  if (cleanBuckets.length && sum !== amount) throw vErr('buckets_sum');

  if (!isInt(p.maxOrderSharePct, 1, 100)) throw vErr('maxOrderSharePct');
  if (!isInt(p.validityDays, 1, 3650)) throw vErr('validityDays');
  if (!isInt(p.budgetTotal, amount, 100000000000)) throw vErr('budgetTotal');
  const budgetDaily = p.budgetDaily == null ? 0 : p.budgetDaily;
  if (!isInt(budgetDaily, 0, 100000000000)) throw vErr('budgetDaily');
  // 0 — чекловсиз; акс ҳолда камида битта рағбат (бўлмаса claimIncentive ҳар доим DAILY_BUDGET_EXHAUSTED) ва
  // умумий бюджетдан ошмасин (эга 2026-11-28).
  if (budgetDaily !== 0 && (budgetDaily < amount || budgetDaily > p.budgetTotal)) throw vErr('budgetDaily');
  const startAtMs = toMs(p.startAt);
  const endAtMs = toMs(p.endAt);
  if (startAtMs != null && endAtMs != null && endAtMs <= startAtMs) throw vErr('endAt');

  return {
    key, title, stage, internalPhones, pilotDistrictIds,
    audience: { gender, ageMin, ageMax, requireCar, newUsersSinceMs },
    amount, buckets: cleanBuckets, maxOrderSharePct: p.maxOrderSharePct, validityDays: p.validityDays,
    budgetTotal: p.budgetTotal, budgetDaily, startAtMs, endAtMs,
  };
}

/**
 * Босқич дарвозаси (соф; ЯГОНА манба — evaluateEligibility ва invite_bonus.js): off → PROGRAM_OFF; internal — фақат
 * `internalPhones`; pilot — `internalPhones` ёки фойдаланувчи тумани `pilotDistrictIds`да; бошқа қиймат (public) — ҳамма
 * (аввалги хулқ ўзгармади; номаълум босқични чақирувчи ўзи текширади). → null (рухсат) ёки рад коди.
 */
function stageGate(program, user, ctx) {
  const p = program || {};
  const u = user || {};
  const stage = p.stage || 'off';
  if (stage === 'off') return 'PROGRAM_OFF';
  const internal = Array.isArray(p.internalPhones) && p.internalPhones.includes((ctx || {}).uid);
  if (stage === 'internal' && !internal) return 'NOT_IN_STAGE';
  if (stage === 'pilot' && !internal) {
    const district = String(u.districtId || '').trim();
    if (!district || !(p.pilotDistrictIds || []).includes(district)) return 'NOT_IN_STAGE';
  }
  return null;
}

/**
 * Фойдаланувчи дастурга мос келадими (соф функция). Бюджет ва «аллақачон олган» — транзакцияда.
 * ctx: { nowMs, uid, registeredMs (Firebase Auth яратилган вақт — телефондан ўзгармайди) }.
 */
function evaluateEligibility(program, user, ctx) {
  const p = program || {};
  const u = user || {};
  const a = p.audience || {};
  const gate = stageGate(p, u, ctx);
  if (gate) return { ok: false, code: gate };
  const startAtMs = toMs(p.startAt);
  const endAtMs = toMs(p.endAt);
  if (startAtMs != null && ctx.nowMs < startAtMs) return { ok: false, code: 'NOT_STARTED' };
  if (endAtMs != null && ctx.nowMs >= endAtMs) return { ok: false, code: 'ENDED' };
  const since = toMs(a.newUsersSince);
  if (since == null || ctx.registeredMs == null || ctx.registeredMs < since) return { ok: false, code: 'NOT_NEW_USER' };
  if (a.gender && a.gender !== 'any' && String(u.gender || '') !== a.gender) return { ok: false, code: 'GENDER_MISMATCH' };
  const needAge = (a.ageMin || 0) > 0 || (a.ageMax != null && a.ageMax < 120);
  if (needAge) {
    const birth = parseBirthDate(u.birthDate);
    if (!birth) return { ok: false, code: 'AGE_UNKNOWN' };
    const age = ageAt(birth, ctx.nowMs);
    if (age < (a.ageMin || 0) || age > (a.ageMax == null ? 120 : a.ageMax)) return { ok: false, code: 'AGE_OUT_OF_RANGE' };
  }
  if (a.requireCar === true && !hasCarProfile(u)) return { ok: false, code: 'CAR_PROFILE_REQUIRED' };
  return { ok: true };
}

function grantIdOf(programId, uid) {
  return `${programId}_${uid}`;
}

// ── AVA дўкони буюртмасида сарфлаш (2-босқич) ─────────────────────────────────
// Қоида (эга 2026-11-02 қарорлари асосида):
//  • рағбат фақат МАҲСУЛОТ суммасини қоплайди (етказиш ҳақи — ҳамён/нақд);
//  • ҳар грант ўз `maxOrderSharePct` чегарасидан ошмайди (ўзи қоплай оладиган туркумлар
//    суммасининг фоизи) ва ўз туркум қолдиқларидан;
//  • бир қатор суммасини фақат бир марта қоплаш мумкин; муддати яқинроқ грант биринчи;
//  • туркумсиз маҳсулот — `general` (фақат «any» грант қоплайди).
// Натижа буюртма суммасини КАМАЙТИРАДИ (`total` = нетто) — курьер/касса/чек ўзгаришсиз тўғри ишлайди.

const BUCKET_ANY = 'any';

function normCategory(c) {
  const s = String(c || '').trim().toLowerCase();
  return CATEGORY_RE.test(s) ? s : 'general';
}

/**
 * Соф функция. grants: [{id, programId, remaining, buckets:{k:int}, maxOrderSharePct, expiresAtMs}],
 * lines: [{category, total}] → { total, perGrant:[{grantId, programId, amount, byBucket}], itemsTotal }.
 * opts.orderCapAmount (бутун ≥ 0) — БУЮРТМА бўйича барча грантлар жами чегараси («AVA оилавий бонус», эга 2026-12-24 D5:
 * «битта буюртма товарларининг кўпи билан 50%»; аввал ҳар грант алоҳида — 2 грант 100% гача қоплар эди). Берилмаса — эскидек.
 */
function computeIncentivePlan(grants, lines, nowMs, opts = {}) {
  const cap = opts && Number.isSafeInteger(opts.orderCapAmount) ? Math.max(0, opts.orderCapAmount) : null;
  const lineAvail = {};
  const lineBase = {};
  let itemsTotal = 0;
  for (const l of lines || []) {
    const c = normCategory(l && l.category);
    const t = Math.max(0, Math.trunc(Number(l && l.total) || 0));
    lineAvail[c] = (lineAvail[c] || 0) + t;
    lineBase[c] = (lineBase[c] || 0) + t;
    itemsTotal += t;
  }
  const active = (grants || [])
    .filter((g) => Number.isSafeInteger(g.remaining) && g.remaining > 0 && g.expiresAtMs != null && g.expiresAtMs > nowMs)
    .sort((a, b) => (a.expiresAtMs - b.expiresAtMs) || String(a.id).localeCompare(String(b.id)));
  const perGrant = [];
  let total = 0;
  for (const g of active) {
    const pct = Math.min(100, Math.max(1, Math.trunc(Number(g.maxOrderSharePct) || 0)));
    const keys = Object.keys(g.buckets || {})
      .filter((k) => Number.isSafeInteger(g.buckets[k]) && g.buckets[k] > 0)
      .sort((a, b) => Number(a === BUCKET_ANY) - Number(b === BUCKET_ANY));
    if (!keys.length) continue;
    const coversAll = keys.includes(BUCKET_ANY);
    const targetsOf = (k) => (k === BUCKET_ANY ? Object.keys(lineAvail).sort() : (k.includes('+') ? k.split('+') : [k]));
    const cats = coversAll
      ? Object.keys(lineBase)
      : [...new Set(keys.flatMap(targetsOf))].filter((c) => lineBase[c] > 0);
    const base = cats.reduce((s, c) => s + (lineBase[c] || 0), 0);
    let capLeft = Math.min(Math.floor(base * pct / 100), g.remaining);
    if (cap != null) capLeft = Math.min(capLeft, cap - total);
    if (capLeft <= 0) continue;
    const byBucket = {};
    let used = 0;
    for (const k of keys) {
      let bucketLeft = g.buckets[k];
      const targets = targetsOf(k);
      for (const c of targets) {
        if (capLeft <= 0 || bucketLeft <= 0) break;
        const take = Math.min(capLeft, bucketLeft, lineAvail[c] || 0);
        if (take <= 0) continue;
        lineAvail[c] -= take;
        capLeft -= take;
        bucketLeft -= take;
        used += take;
        byBucket[k] = (byBucket[k] || 0) + take;
      }
    }
    if (used > 0) {
      perGrant.push({ grantId: g.id, programId: g.programId, amount: used, byBucket });
      total += used;
    }
  }
  return { total, perGrant, itemsTotal };
}

function grantFromDoc(d) {
  const x = d.data() || {};
  const buckets = {};
  Object.entries(x.buckets || {}).forEach(([k, v]) => { if (Number.isSafeInteger(v)) buckets[k] = v; });
  return {
    id: d.id, ref: d.ref, programId: x.programId, uid: x.uid, status: x.status,
    remaining: Number.isSafeInteger(x.remaining) ? x.remaining : 0, buckets,
    maxOrderSharePct: x.maxOrderSharePct, expiresAtMs: toMs(x.expiresAt),
    // Амалдаги муддат ҳисоби учун ([effectiveExpiry]): яратилган вақт ва (материаллашган бўлса) асл муддат.
    createdAtMs: toMs(x.createdAt), expiresAtBaseMs: toMs(x.expiresAtBase),
  };
}

/** Транзакция ичида (ЁЗИШДАН ОЛДИН): фойдаланувчининг фаол грантлари. */
async function readActiveGrantsInTx(t, db, uid) {
  const snap = await t.get(db.collection(GRANTS).where('uid', '==', uid).where('status', '==', 'active'));
  return snap.docs.map(grantFromDoc);
}

/** Режани ёзиш: грант қолдиқлари, users.incentiveBalance, дастур counters, ўзгармас журнал. */
function applyIncentiveSpendInTx(t, db, admin, { uid, grants, plan, orderId }) {
  if (!plan || plan.total <= 0) return;
  const FieldValue = admin.firestore.FieldValue;
  for (const pg of plan.perGrant) {
    const g = grants.find((x) => x.id === pg.grantId);
    if (!g) throw new Error(`incentive grant missing ${pg.grantId}`);
    const remaining = g.remaining - pg.amount;
    if (remaining < 0) throw new Error('incentive overspend');
    const buckets = { ...g.buckets };
    Object.entries(pg.byBucket).forEach(([k, v]) => { buckets[k] = (buckets[k] || 0) - v; });
    t.update(g.ref, { remaining, buckets, status: remaining > 0 ? 'active' : 'spent', updatedAt: FieldValue.serverTimestamp() });
    programCounterIncInTx(t, db, FieldValue, pg.programId, { spentAmount: pg.amount }, { seed: pg.grantId });
    t.create(db.collection(LEDGER).doc(`spend_${orderId}_${pg.grantId}`), {
      type: 'spend', uid, programId: pg.programId, grantId: pg.grantId, amount: pg.amount,
      byBucket: pg.byBucket, orderId, actor: uid, at: FieldValue.serverTimestamp(),
    });
  }
  t.update(db.collection('users').doc(uid), {
    incentiveBalance: FieldValue.increment(-plan.total), incentiveUpdatedAt: FieldValue.serverTimestamp(),
  });
}

/** Бекор қилишда (ЎҚИШ босқичи): буюртмада ишлатилган грантлар. */
async function prepareIncentiveRefundInTx(t, db, orderId, od) {
  const applied = Number.isSafeInteger(od && od.incentiveApplied) ? od.incentiveApplied : 0;
  const list = Array.isArray(od && od.incentiveGrants) ? od.incentiveGrants : [];
  const uid = String((od && od.incentiveUid) || '');
  if (applied <= 0 || !list.length || !UID_RE.test(uid)) return null;
  const entries = [];
  for (const pg of list) {
    if (!pg || !pg.grantId || !Number.isSafeInteger(pg.amount) || pg.amount <= 0) continue;
    const ref = db.collection(GRANTS).doc(String(pg.grantId));
    const ledgerRef = db.collection(LEDGER).doc(`refund_${orderId}_${pg.grantId}`);
    const [snap, ledgerSnap] = await Promise.all([t.get(ref), t.get(ledgerRef)]);
    entries.push({ pg, ref, snap, ledgerRef, done: ledgerSnap.exists });
  }
  // Амалдаги муддат учун тўхташ ҳолати (фақат муддати тўхташга боғлиқ дастурлар; ЎҚИШ босқичи — шу транзакцияда).
  const pauses = await readSpendPauses((r) => t.get(r), db, entries.map((e) => e.pg.programId));
  return { uid, orderId, entries, pauses };
}

/**
 * Бекор қилишда (ЁЗИШ босқичи). Грант фаол/сарфланган ва муддати ўтмаган — қолдиқ ва туркумлар
 * тикланади; муддати ўтган/бекор қилинган — қайтарилмайди (журналда `refund_forfeit`). Идемпотент.
 * → ҳақиқатда тикланган сумма.
 */
function commitIncentiveRefundInTx(t, db, admin, ctx, { actor, nowMs }) {
  if (!ctx) return 0;
  const FieldValue = admin.firestore.FieldValue;
  let restored = 0;
  for (const e of ctx.entries) {
    if (e.done) continue;
    const g = e.snap.exists ? e.snap.data() : null;
    // Амалдаги муддат (сарф тўхтаган кунлар қайтарилади; тўхтаб турганда грант куймайди) — [effectiveExpiry].
    const pid = String((g && g.programId) || e.pg.programId || '');
    const exp = g ? effectiveExpiry({ ...grantExpiryInput(g), programId: pid }, (ctx.pauses || {})[pid], nowMs) : null;
    const ok = g && (g.status === 'active' || g.status === 'spent') && expiryAlive(exp, nowMs);
    if (ok) {
      const buckets = { ...(g.buckets || {}) };
      Object.entries(e.pg.byBucket || {}).forEach(([k, v]) => {
        if (Number.isSafeInteger(v)) buckets[k] = (Number.isSafeInteger(buckets[k]) ? buckets[k] : 0) + v;
      });
      t.update(e.ref, {
        remaining: (Number.isSafeInteger(g.remaining) ? g.remaining : 0) + e.pg.amount,
        buckets, status: 'active', updatedAt: FieldValue.serverTimestamp(),
      });
      programCounterIncInTx(t, db, FieldValue, e.pg.programId, { spentAmount: -e.pg.amount },
        { seed: e.pg.grantId, nowMs, dayIncs: { refundedAmount: e.pg.amount } });
      restored += e.pg.amount;
    } else if (g) {
      // L13: ҳисоб ўчиб куйган грант — forfeitedAmount; муддати ўтган/бекор қилинган — expiredAmount (аввалгидек).
      const lostKey = g.status === 'forfeited' ? 'forfeitedAmount' : 'expiredAmount';
      programCounterIncInTx(t, db, FieldValue, e.pg.programId, { spentAmount: -e.pg.amount, [lostKey]: e.pg.amount },
        { seed: e.pg.grantId, nowMs, dayIncs: { [lostKey]: e.pg.amount } });
    }
    t.create(e.ledgerRef, {
      type: ok ? 'refund' : 'refund_forfeit', uid: ctx.uid, programId: e.pg.programId, grantId: e.pg.grantId,
      amount: e.pg.amount, byBucket: e.pg.byBucket || {}, orderId: ctx.orderId, actor, at: FieldValue.serverTimestamp(),
    });
  }
  if (restored > 0) {
    t.update(db.collection('users').doc(ctx.uid), {
      incentiveBalance: FieldValue.increment(restored), incentiveUpdatedAt: FieldValue.serverTimestamp(),
    });
  }
  return restored;
}

function attachIncentives(exportsObj, deps) {
  const { functions, db, admin, callerPhone, canonicalUid, requireCallerRoles, phoneGate } = deps;
  const HttpsError = functions.https.HttpsError;
  const FieldValue = admin.firestore.FieldValue;
  const Timestamp = admin.firestore.Timestamp;
  const ts = () => FieldValue.serverTimestamp();
  const fail = (status, code) => new HttpsError(status, code, { code });
  const mask = (p) => `***${String(p || '').slice(-4)}`;
  const log = (o) => console.log(JSON.stringify({ module: 'incentives', ...o }));

  function requireUser(context) {
    if (!context || !context.auth) throw new HttpsError('unauthenticated', 'Authentication required');
    const uid = canonicalUid(callerPhone(context));
    if (!UID_RE.test(uid)) throw fail('unauthenticated', 'PHONE_REQUIRED');
    return uid;
  }

  /** Рўйхатдан ўтган вақт — Firebase Auth (сервер манбаси). Олиб бўлмаса — null (янги деб ҳисобланмайди). */
  async function registeredMsOf(context) {
    try {
      const rec = await admin.auth().getUser(context.auth.uid);
      const t = Date.parse(rec.metadata && rec.metadata.creationTime);
      return Number.isFinite(t) ? t : null;
    } catch (e) {
      log({ action: 'registeredMs', result: 'error', message: String(e && e.message).slice(0, 120) });
      return null;
    }
  }

  function programPublicView(id, p) {
    return {
      programId: id, key: p.key, title: p.title || {}, amount: p.amount,
      buckets: p.buckets || [], maxOrderSharePct: p.maxOrderSharePct, validityDays: p.validityDays,
      requireCar: (p.audience || {}).requireCar === true,
    };
  }

  /**
   * Менга тегишли таклифлар (илова табриклаш/таклиф ойнаси учун). Ёпиқ (off) дастурлар қайтмайди.
   * `needsCar` — фақат машина профили етишмайди (бошқа шартлар мос): «Машинангизни киритинг» таклифи.
   */
  // Бош экран — иссиқ callable, 512 MB (эга 2026-12-15); Европа нусхаси getMyIncentiveOffersEu (home_callables_eu.js).
  exportsObj.getMyIncentiveOffers = functions.runWith(fnCaps.hotCallable()).https.onCall(async (data, context) => {
    const uid = requireUser(context);
    const profRef = db.collection(PROFILES).doc(uid);
    const [progSnap, userSnap, registeredMs, profSnap] = await Promise.all([
      db.collection(PROGRAMS).where('stage', 'in', ['internal', 'pilot', 'public']).get(),
      db.collection('users').doc(uid).get(),
      registeredMsOf(context),
      profRef.get(),
    ]);
    const rawUser = userSnap.exists ? userSnap.data() : {};
    // Рўйхатдан кейинги биринчи чақирувда жинс/сана муҳрланади (бир марта; кейин ўзгармайди).
    const frozen = profSnap.exists ? profSnap.data() : {};
    const patch = frozenPatch(rawUser, frozen);
    // N+1 йўқ (тезлик аудити 12-14: p50 1684 мс, p95 2360 мс; эга 2026-12-15 «ок»): аввал ҳар дастур учун грант
    // КЕТМА-КЕТ ўқиларди. Энди барча грантлар битта `getAll` (тартиби — дастурлар тартиби) муҳр ёзуви билан ПАРАЛЛЕЛ.
    // Натижа аввалгидек: муҳр ёзилгунча жавоб қайтмайди, таклифлар тартиби ва шакли ўзгармади.
    const grantRefs = progSnap.docs.map((d) => db.collection(GRANTS).doc(grantIdOf(d.id, uid)));
    const [grantSnaps] = await Promise.all([
      grantRefs.length ? db.getAll(...grantRefs) : [],
      Object.keys(patch).length
        ? profRef.set({ uid, ...patch, updatedAt: ts(), ...(profSnap.exists ? {} : { createdAt: ts() }) }, { merge: true })
        : null,
    ]);
    const user = withFrozen(rawUser, { ...frozen, ...patch });
    const nowMs = Date.now();
    const offers = [];
    for (const [i, d] of progSnap.docs.entries()) {
      const p = d.data();
      if (SERVER_GRANTED_PROGRAM_IDS.includes(d.id)) continue;
      const grantSnap = grantSnaps[i];
      if (grantSnap.exists) {
        const g = grantSnap.data();
        offers.push({ ...programPublicView(d.id, p), claimed: true, remaining: g.remaining || 0, status: g.status });
        continue;
      }
      const el = evaluateEligibility(p, user, { nowMs, uid, registeredMs });
      if (el.ok) offers.push({ ...programPublicView(d.id, p), claimed: false, eligible: true });
      else if (el.code === 'CAR_PROFILE_REQUIRED') offers.push({ ...programPublicView(d.id, p), claimed: false, eligible: false, needsCar: true });
    }
    return { ok: true, offers, incentiveBalance: Number.isSafeInteger(user.incentiveBalance) ? user.incentiveBalance : 0 };
  });

  /** data: { programId } → { ok, grantId, amount, duplicate }. Идемпотент; бюджет транзакцияда. */
  exportsObj.claimIncentive = functions.https.onCall(async (data, context) => {
    const started = Date.now();
    const uid = requireUser(context);
    const programId = String((data && data.programId) || '').trim();
    if (!ID_RE.test(programId)) throw fail('invalid-argument', 'PROGRAM_INVALID');
    if (SERVER_GRANTED_PROGRAM_IDS.includes(programId)) throw fail('failed-precondition', 'PROGRAM_SPECIAL');
    const registeredMs = await registeredMsOf(context);
    const grantId = grantIdOf(programId, uid);
    const progRef = db.collection(PROGRAMS).doc(programId);
    const grantRef = db.collection(GRANTS).doc(grantId);
    const userRef = db.collection('users').doc(uid);
    const profRef = db.collection(PROFILES).doc(uid);
    // Ega 2026-12-06: darvoza yoqilsa rag'bat faqat Telegram orqali tasdiqlangan raqamga. Allaqachon olingan
    // (takror chaqiruv) — darvozasiz `duplicate` qaytadi (idempotentlik, §21).
    if (phoneGate && (await phoneGate.appliesTo(uid)) && !(await grantRef.get()).exists) {
      await phoneGate.assertVerifiedFor(uid, 'claimIncentive');
    }

    const out = await db.runTransaction(async (t) => {
      const nowMs = Date.now();
      const dayRef = db.collection(DAYS).doc(`${programId}_${tashkentDayKey(nowMs)}`);
      const [progSnap, grantSnap, userSnap, daySnap, profSnap] = await Promise.all([
        t.get(progRef), t.get(grantRef), t.get(userRef), t.get(dayRef), t.get(profRef),
      ]);
      if (grantSnap.exists) return { duplicate: true, amount: grantSnap.data().amount };
      // L10 (REVIEW_pre_C): «AVA оилавий бонус» рўйхат гранти (ava_reg) women_100k ЎРНИГА (D1, Q2) — rollback'дан кейин эски
      // дастур қайта ёқилса ҳам иккаласи берилмайди (умрда бир марта).
      if (programId === WOMEN_WELCOME_ID) {
        const pk = /^\d{9}$/.test(uid) ? `998${uid}` : uid;
        if ((await t.get(db.collection(GRANTS).doc(`ava_reg_${pk}`))).exists) return { rejected: 'ALREADY_HAD_WELCOME' };
      }
      if (!progSnap.exists) throw fail('not-found', 'PROGRAM_INVALID');
      if (!userSnap.exists) throw fail('failed-precondition', 'PHONE_REQUIRED');
      const rb = await readRegionBudgetInTx(t, db, userSnap.data());
      const p = progSnap.data();
      const frozen = profSnap.exists ? profSnap.data() : {};
      const patch = frozenPatch(userSnap.data(), frozen);
      const el = evaluateEligibility(p, withFrozen(userSnap.data(), { ...frozen, ...patch }), { nowMs, uid, registeredMs });
      if (!el.ok) {
        // Рад этилса ҳам муҳр ёзилади (кейинги уринишда жинсни алмаштириш ёрдам бермасин).
        if (Object.keys(patch).length) t.set(profRef, { uid, ...patch, updatedAt: ts() }, { merge: true });
        return { rejected: el.code };
      }
      if (Object.keys(patch).length) t.set(profRef, { uid, ...patch, updatedAt: ts() }, { merge: true });
      const counters = p.counters || {};
      const granted = Number.isSafeInteger(counters.grantedAmount) ? counters.grantedAmount : 0;
      if (granted + p.amount > p.budgetTotal) throw fail('resource-exhausted', 'BUDGET_EXHAUSTED');
      const dayUsed = daySnap.exists && Number.isSafeInteger(daySnap.data().grantedAmount) ? daySnap.data().grantedAmount : 0;
      if (p.budgetDaily > 0 && dayUsed + p.amount > p.budgetDaily) throw fail('resource-exhausted', 'DAILY_BUDGET_EXHAUSTED');
      if (!regionAllows(rb, p.amount)) throw fail('resource-exhausted', 'REGION_BUDGET_EXHAUSTED');
      applyRegionGrantInTx(t, rb, p.amount, FieldValue);

      const buckets = {};
      if (Array.isArray(p.buckets) && p.buckets.length) p.buckets.forEach((b) => { buckets[b.category] = b.amount; });
      else buckets.any = p.amount;
      const expiresAt = Timestamp.fromMillis(nowMs + p.validityDays * 86400000);
      t.create(grantRef, {
        uid, programId, programKey: p.key, amount: p.amount, remaining: p.amount, buckets,
        maxOrderSharePct: p.maxOrderSharePct, status: 'active', expiresAt,
        createdAt: ts(), updatedAt: ts(),
      });
      t.update(userRef, { incentiveBalance: FieldValue.increment(p.amount), incentiveUpdatedAt: ts() });
      t.update(progRef, {
        'counters.grantedAmount': FieldValue.increment(p.amount),
        'counters.grantedCount': FieldValue.increment(1),
        updatedAt: ts(),
      });
      t.set(dayRef, { programId, day: tashkentDayKey(nowMs), grantedAmount: FieldValue.increment(p.amount), updatedAt: ts() }, { merge: true });
      t.create(db.collection(LEDGER).doc(`grant_${grantId}`), {
        type: 'grant', uid, programId, grantId, amount: p.amount, buckets, actor: uid, at: ts(),
      });
      return { duplicate: false, amount: p.amount };
    });
    if (out.rejected) {
      log({ action: 'claimIncentive', userId: mask(uid), programId, result: 'rejected', errorCode: out.rejected, durationMs: Date.now() - started });
      throw fail('failed-precondition', out.rejected);
    }
    log({ action: 'claimIncentive', userId: mask(uid), programId, result: out.duplicate ? 'duplicate' : 'granted', amount: out.amount, durationMs: Date.now() - started });
    return { ok: true, grantId, amount: out.amount, duplicate: out.duplicate };
  });

  async function requireAdmin(context) {
    return requireCallerRoles(context, ADMIN_ROLES, 'Admin only');
  }

  /** data: { programId?, ...program } → { ok, programId, created }. counters ўзгармайди. */
  exportsObj.adminUpsertIncentiveProgram = functions.https.onCall(async (data, context) => {
    const actor = await requireAdmin(context);
    let clean;
    try {
      clean = validateProgram(data || {});
    } catch (e) {
      throw fail('invalid-argument', e.code || 'VALIDATION');
    }
    const reqId = String((data && data.programId) || '').trim();
    if (reqId && !ID_RE.test(reqId)) throw fail('invalid-argument', 'PROGRAM_INVALID');
    const ref = reqId ? db.collection(PROGRAMS).doc(reqId) : db.collection(PROGRAMS).doc(clean.key);
    if (isSpecialProgram(ref.id, null) || isSpecialProgram(clean.key, null)) throw fail('failed-precondition', 'PROGRAM_SPECIAL');
    const doc = {
      key: clean.key, title: clean.title, stage: clean.stage,
      internalPhones: clean.internalPhones, pilotDistrictIds: clean.pilotDistrictIds,
      audience: {
        gender: clean.audience.gender, ageMin: clean.audience.ageMin, ageMax: clean.audience.ageMax,
        requireCar: clean.audience.requireCar, newUsersSince: Timestamp.fromMillis(clean.audience.newUsersSinceMs),
      },
      amount: clean.amount, buckets: clean.buckets, maxOrderSharePct: clean.maxOrderSharePct,
      validityDays: clean.validityDays, budgetTotal: clean.budgetTotal, budgetDaily: clean.budgetDaily,
      startAt: clean.startAtMs == null ? null : Timestamp.fromMillis(clean.startAtMs),
      endAt: clean.endAtMs == null ? null : Timestamp.fromMillis(clean.endAtMs),
      updatedAt: ts(), updatedBy: actor,
    };
    const created = await db.runTransaction(async (t) => {
      const snap = await t.get(ref);
      if (snap.exists) {
        const prev = snap.data();
        if (isSpecialProgram(ref.id, prev)) throw fail('failed-precondition', 'PROGRAM_SPECIAL');
        // «Янги дастур» (programId йўқ) мавжуд калит билан — устидан ёзилмайди.
        if (!reqId) throw fail('already-exists', 'PROGRAM_KEY_TAKEN');
        // Бюджетни берилгандан камайтириб бўлмайди.
        const granted = ((prev.counters || {}).grantedAmount) || 0;
        if (clean.budgetTotal < granted) throw fail('invalid-argument', 'VALIDATION_budgetTotal_below_granted');
        t.update(ref, { ...doc, version: FieldValue.increment(1) });
      } else {
        t.create(ref, {
          ...doc, version: 1, createdAt: ts(), createdBy: actor,
          counters: { grantedAmount: 0, grantedCount: 0, spentAmount: 0, expiredAmount: 0, revokedAmount: 0 },
        });
      }
      t.create(db.collection('admin_audit').doc(), {
        action: snap.exists ? 'incentiveProgramUpdate' : 'incentiveProgramCreate',
        programId: ref.id, actor, stage: clean.stage, amount: clean.amount,
        budgetTotal: clean.budgetTotal, at: ts(),
      });
      return !snap.exists;
    });
    log({ action: 'adminUpsertIncentiveProgram', programId: ref.id, actor: mask(actor), created });
    return { ok: true, programId: ref.id, created };
  });

  /**
   * data: { uid } — админ жинс/туғилган сана ўзгаришини ТАСДИҚЛАГАНДАН кейин муҳрни users ҳужжатидаги
   * янги қийматга алмаштириш («Админ тасдиқлари» экрани чақиради). Аудит: admin_audit.
   */
  exportsObj.adminResyncIncentiveProfile = functions.https.onCall(async (data, context) => {
    const actor = await requireCallerRoles(context, ADMIN_ROLES, 'Admin only'); // dispatcher ЭМАС (эга 2026-12-07)
    const uid = String((data && data.uid) || '').replace(/\D/g, '');
    if (!UID_RE.test(uid)) throw fail('invalid-argument', 'PHONE_REQUIRED');
    const userRef = db.collection('users').doc(uid);
    const profRef = db.collection(PROFILES).doc(uid);
    const out = await db.runTransaction(async (t) => {
      const [userSnap, profSnap] = await Promise.all([t.get(userRef), t.get(profRef)]);
      if (!userSnap.exists) throw fail('not-found', 'USER_NOT_FOUND');
      const u = userSnap.data();
      const prev = profSnap.exists ? profSnap.data() : {};
      const next = {};
      if (FROZEN_GENDERS.includes(u.gender)) next.gender = u.gender;
      if (parseBirthDate(u.birthDate)) next.birthDate = String(u.birthDate).trim();
      t.set(profRef, { uid, ...next, updatedAt: ts(), resyncedBy: actor }, { merge: true });
      t.create(db.collection('admin_audit').doc(), {
        action: 'incentiveProfileResync', userId: uid, actor, at: ts(),
        from: { gender: prev.gender || '', birthDate: prev.birthDate || '' },
        to: { gender: next.gender || '', birthDate: next.birthDate || '' },
      });
      return next;
    });
    log({ action: 'adminResyncIncentiveProfile', userId: mask(uid), actor: mask(actor), result: 'ok' });
    return { ok: true, gender: out.gender || '', birthDate: out.birthDate || '' };
  });

  /** data: { programId, stage } — тез ёқиш/ўчириш. */
  exportsObj.adminSetIncentiveStage = functions.https.onCall(async (data, context) => {
    const actor = await requireAdmin(context);
    const programId = String((data && data.programId) || '').trim();
    const stage = String((data && data.stage) || '');
    if (!ID_RE.test(programId)) throw fail('invalid-argument', 'PROGRAM_INVALID');
    if (!STAGES.includes(stage)) throw fail('invalid-argument', 'VALIDATION_stage');
    if (isSpecialProgram(programId, null)) throw fail('failed-precondition', 'PROGRAM_SPECIAL');
    const ref = db.collection(PROGRAMS).doc(programId);
    await db.runTransaction(async (t) => {
      const snap = await t.get(ref);
      if (!snap.exists) throw fail('not-found', 'PROGRAM_INVALID');
      if (isSpecialProgram(programId, snap.data())) throw fail('failed-precondition', 'PROGRAM_SPECIAL');
      t.update(ref, { stage, updatedAt: ts(), updatedBy: actor });
      t.create(db.collection('admin_audit').doc(), {
        action: 'incentiveStage', programId, actor, from: snap.data().stage || 'off', to: stage, at: ts(),
      });
    });
    log({ action: 'adminSetIncentiveStage', programId, stage, actor: mask(actor) });
    return { ok: true };
  });

  /** «AVA бонус» вилоят бюджетлари (эга 2026-11-30): ҳар вилоят — берилган сумма ва чегара. → { ok, defaultBudget, regions[] }. */
  exportsObj.adminGetRegionBudgets = functions.https.onCall(async (data, context) => {
    await requireAdmin(context);
    const snap = await db.collection(REGION_BUDGETS).limit(100).get();
    const regions = snap.docs.map((d) => ({ regionKey: d.id, ...regionBudgetOf(d.data()), grantedCount: d.get('grantedCount') || 0 }));
    return { ok: true, defaultBudget: DEFAULT_REGION_BUDGET, regions };
  });

  /** Вилоят чегарасини ўзгартириш (admin_audit). data: { regionKey, budget, reason }. Берилгандан кам қилиб бўлмайди. */
  exportsObj.adminSetRegionBudget = functions.https.onCall(async (data, context) => {
    const actor = await requireAdmin(context);
    const d = data || {};
    const regionKey = String(d.regionKey || '').trim();
    const reason = String(d.reason || '').trim();
    if (!(REGION_KEY_RE.test(regionKey) || regionKey === NO_REGION_KEY)) throw fail('invalid-argument', 'VALIDATION_regionKey');
    if (!Number.isSafeInteger(d.budget) || d.budget < 1 || d.budget > MAX_REGION_BUDGET) throw fail('invalid-argument', 'VALIDATION_budget');
    if (reason.length < 3 || reason.length > 300) throw fail('invalid-argument', 'VALIDATION_reason');
    const ref = db.collection(REGION_BUDGETS).doc(regionKey);
    await db.runTransaction(async (t) => {
      const snap = await t.get(ref);
      const cur = regionBudgetOf(snap.exists ? snap.data() : null);
      if (d.budget < cur.granted) throw fail('invalid-argument', 'VALIDATION_budget_below_granted');
      t.set(ref, { regionKey, budget: d.budget, updatedAt: ts(), updatedBy: actor }, { merge: true });
      t.create(db.collection('admin_audit').doc(), {
        action: 'incentiveRegionBudget', regionKey, actor, from: cur.budget, to: d.budget, reason, at: ts(),
      });
    });
    log({ action: 'adminSetRegionBudget', regionKey, budget: d.budget, actor: mask(actor) });
    return { ok: true };
  });

  /** Грантни бекор қилиш (сохта ҳисоб ва ҳ.к.): қолдиқ фойдаланувчидан олинади. data: { grantId, reason }. */
  exportsObj.adminRevokeIncentiveGrant = functions.https.onCall(async (data, context) => {
    const actor = await requireAdmin(context);
    const grantId = String((data && data.grantId) || '').trim();
    const reason = String((data && data.reason) || '').trim().slice(0, 300);
    // + «AVA оилавий бонус» машина гранти: ava_car_<personKey> (M1, 2026-12-25 — биринчи шакл қамрайди); эски шакл
    // ava_car_<давлат рақами> (A-Z0-9, 5–12) — орқага мослик учун қолди.
    if (!/^[A-Za-z0-9_-]{2,60}_\d{9,15}$/.test(grantId) && !/^ava_car_[A-Z0-9]{5,12}$/.test(grantId)) throw fail('invalid-argument', 'GRANT_NOT_FOUND');
    if (reason.length < 3) throw fail('invalid-argument', 'VALIDATION_reason');
    const grantRef = db.collection(GRANTS).doc(grantId);
    const out = await db.runTransaction(async (t) => {
      const g = await t.get(grantRef);
      if (!g.exists) throw fail('not-found', 'GRANT_NOT_FOUND');
      const gd = g.data();
      if (gd.status !== 'active') return { changed: false, amount: 0 };
      const rem = Number.isSafeInteger(gd.remaining) ? gd.remaining : 0;
      const zero = {};
      Object.keys(gd.buckets || {}).forEach((k) => { zero[k] = 0; });
      t.update(grantRef, { status: 'revoked', remaining: 0, buckets: zero, revokedBy: actor, revokeReason: reason, updatedAt: ts() });
      if (rem > 0) {
        t.update(db.collection('users').doc(gd.uid), { incentiveBalance: FieldValue.increment(-rem), incentiveUpdatedAt: ts() });
        programCounterIncInTx(t, db, FieldValue, gd.programId, { revokedAmount: rem }, { seed: grantId, extra: { updatedAt: ts() } });
      }
      t.create(db.collection(LEDGER).doc(`revoke_${grantId}`), {
        type: 'revoke', uid: gd.uid, programId: gd.programId, grantId, amount: rem, actor, reason, at: ts(),
      });
      t.create(db.collection('admin_audit').doc(), {
        action: 'incentiveRevoke', grantId, programId: gd.programId, actor, amount: rem, reason, at: ts(),
      });
      return { changed: true, amount: rem };
    });
    log({ action: 'adminRevokeIncentiveGrant', grantId: grantId.replace(/\d{5}(\d{4})$/, '*****$1'), actor: mask(actor), ...out });
    return { ok: true, ...out };
  });

  /**
   * Бир грантнинг муддатини ёпиш (транзакция; қайта чақирилса — ўзгармайди). → { state: 'expired'|'deferred'|'skip', rem }.
   * Муддати тўхташга боғлиқ дастур ([SPEND_PAUSE_PROGRAMS]) — АМАЛДАГИ муддат бўйича ([effectiveExpiry]; дастур ҳужжати шу
   * транзакцияда ўқилади): ҳали яроқли бўлса грант КУЙМАЙДИ, сақланган `expiresAt` амалдаги қийматга сурилади (`deferred`;
   * асл қиймат `expiresAtBase`да) — sweep сўрови шу грантда тўхтаб қолмайди.
   */
  async function expireGrantDetailed(grantRef, nowMs) {
    return db.runTransaction(async (t) => {
      const g = await t.get(grantRef);
      if (!g.exists) return { state: 'skip', rem: 0 };
      const gd = g.data();
      const stored = toMs(gd.expiresAt);
      if (gd.status !== 'active' || stored == null) return { state: 'skip', rem: 0 };
      const pauses = await readSpendPauses((r) => t.get(r), db, [gd.programId]);
      const eff = effectiveExpiry(grantExpiryInput(gd), pauses[String(gd.programId || '')], nowMs);
      if (expiryAlive(eff, nowMs)) {
        if (stored <= nowMs && eff.ms > stored) {
          t.update(grantRef, { expiresAt: Timestamp.fromMillis(eff.ms), expiresAtBase: gd.expiresAtBase || gd.expiresAt, updatedAt: ts() });
          return { state: 'deferred', rem: 0 };
        }
        return { state: 'skip', rem: 0 };
      }
      const rem = Number.isSafeInteger(gd.remaining) ? gd.remaining : 0;
      const zero = {};
      Object.keys(gd.buckets || {}).forEach((k) => { zero[k] = 0; });
      t.update(grantRef, { status: 'expired', remaining: 0, buckets: zero, updatedAt: ts() });
      if (rem > 0) {
        t.update(db.collection('users').doc(gd.uid), { incentiveBalance: FieldValue.increment(-rem), incentiveUpdatedAt: ts() });
        programCounterIncInTx(t, db, FieldValue, gd.programId, { expiredAmount: rem }, { seed: grantRef.id, nowMs, extra: { updatedAt: ts() } });
      }
      t.create(db.collection(LEDGER).doc(`expire_${grantRef.id}`), {
        type: 'expire', uid: gd.uid, programId: gd.programId, grantId: grantRef.id, amount: rem, actor: 'system', at: ts(),
      });
      return { state: 'expired', rem };
    });
  }
  /** Аввалги имзо: → куйган қолдиқ (куймаган бўлса 0). */
  async function expireGrant(grantRef, nowMs) {
    return (await expireGrantDetailed(grantRef, nowMs)).rem;
  }

  async function runExpirySweep(nowMs, maxBatches = 20) {
    let expired = 0; let amount = 0; let deferred = 0;
    for (let i = 0; i < maxBatches; i++) {
      const snap = await db.collection(GRANTS)
        .where('status', '==', 'active')
        .where('expiresAt', '<=', Timestamp.fromMillis(nowMs))
        .orderBy('expiresAt', 'asc')
        .limit(100)
        .get();
      if (snap.empty) break;
      for (const d of snap.docs) {
        const r = await expireGrantDetailed(d.ref, nowMs);
        if (r.state === 'deferred') deferred += 1;
        else { expired += 1; amount += r.rem; }
      }
      if (snap.size < 100) break;
    }
    return { expired, amount, deferred };
  }

  /**
   * Ўз грантларимнинг АМАЛДАГИ муддати (эга 2026-12-25: сарф тўхтаган кунлар қайтарилади). Фақат муддати тўхташга боғлиқ
   * дастур (`ava_family_bonus`) ФАОЛ грантлари — илова шулар учун сақланган `expiresAt` ўрнига шуни кўрсатади.
   * → { ok, grants: [{grantId, expiresAtMs, frozen}] }. Ёзув йўқ; ўқиш: ≤ 2 сўров + 1 ҳужжат.
   */
  exportsObj.getMyIncentiveExpiry = functions.https.onCall(async (data, context) => {
    const uid = requireUser(context);
    const ids = [uid, ...(uid.length === 12 && uid.startsWith('998') ? [uid.slice(3)] : [])];
    const v = await readGrantExpiryView(db, ids, Date.now(), { activeOnly: true });
    return { ok: true, grants: v.grants.map((g) => ({ grantId: g.grantId, expiresAtMs: g.expiresAtMs, frozen: g.frozen })) };
  });

  /**
   * Саватча учун олдиндан ҳисоб (ёзув йўқ): data { items:[{productId, qty}], pricingVersion } →
   * { ok, incentiveTotal, itemsTotal, perGrant }. Буюртмадаги ҳисоб билан БИР функция ([computeIncentivePlan]).
   */
  exportsObj.previewIncentiveForOrder = functions.https.onCall(async (data, context) => {
    const uid = requireUser(context);
    const reprice = deps.repricePlatformOrderFromCatalog;
    if (typeof reprice !== 'function') throw fail('failed-precondition', 'PREVIEW_UNAVAILABLE');
    const priced = await reprice(data && data.items, data && data.pricingVersion);
    const [snap, userSnap] = await Promise.all([
      db.collection(GRANTS).where('uid', '==', uid).where('status', '==', 'active').get(), db.collection('users').doc(uid).get()]);
    // Буюртмадаги ҳисоб билан бир йўл («AVA оилавий бонус» сарф қоидаси — family_bonus.planWithRules).
    const fb = require('./family_bonus');
    const rules = await fb.readSpendRules((ref) => ref.get(), db, uid, userSnap.exists ? userSnap.data() : null);
    const lines = priced.items.map((it) => ({ category: it.incentiveCategory, total: it.total }));
    const goods = lines.reduce((s, l) => s + Math.max(0, Math.trunc(Number(l.total) || 0)), 0);
    const plan = fb.planWithRules(snap.docs.map(grantFromDoc), lines, Date.now(), rules, goods);
    return {
      ok: true, incentiveTotal: plan.total, itemsTotal: plan.itemsTotal,
      perGrant: plan.perGrant.map((p) => ({ programId: p.programId, amount: p.amount, byBucket: p.byBucket })),
    };
  });

  exportsObj.incentiveExpirySweep = functions.runWith(fnCaps.scheduler()).pubsub
    .schedule('every day 03:10').timeZone('Asia/Tashkent')
    .onRun(async () => {
      const res = await runExpirySweep(Date.now());
      log({ action: 'incentiveExpirySweep', ...res });
      return null;
    });

  return { runExpirySweep, expireGrant };
}

module.exports = {
  attachIncentives, validateProgram, evaluateEligibility, parseBirthDate, ageAt, hasCarProfile,
  frozenPatch, withFrozen,
  tashkentDayKey, grantIdOf, STAGES, SPECIAL_PROGRAM_IDS, isSpecialProgram,
  PROGRAMS, GRANTS, LEDGER, DAYS, INVITE_BONUS_ID, SERVER_GRANTED_PROGRAM_IDS, stageGate,
  programCounterIncInTx, readProgramCounters, counterShardOf, PROGRAM_COUNTERS, COUNTER_SHARDS,
  computeIncentivePlan, normCategory, readActiveGrantsInTx, applyIncentiveSpendInTx,
  REGION_BUDGETS, DEFAULT_REGION_BUDGET, MAX_REGION_BUDGET, NO_REGION_KEY, regionKeyOf, regionBudgetOf, regionAllows,
  readRegionBudgetInTx, applyRegionGrantInTx, isComboBucket, comboBucketOf,
  prepareIncentiveRefundInTx, commitIncentiveRefundInTx,
  grantFromDoc, readProgramDayCounters, dayCounterDocId,
  SPEND_PAUSE_PROGRAMS, SPEND_PAUSE_INTERVALS_MAX, spendPauseOf, grantExpiryInput, effectiveExpiry, expiryAlive, readSpendPauses,
  readGrantExpiryView,
};
