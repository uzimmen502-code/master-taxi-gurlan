'use strict';

/**
 * Навбат (`queue/{driverId}`) trigger'и — СЕРВЕР томони (эга 2026-12-15).
 *
 * 1) Marshrut навбатидаги ўрин — СЕРВЕРДА ҳисобланади («тузат», 3-тўлқин).
 *
 * Аввал (ilova `marshrut_driver_repository.dart` `watchQueuePosition`): ҳар онлайн ҳайдовчи БУТУН
 * фаол навбатни (`queue` where taxiType=='marshrut' && isActive==true) тинглар эди, heartbeat эса
 * ҳар 30 с `queue/{id}` га ёзарди → ҳар ёзув N тингловчига 1 тадан ўқиш → соатига ~120·N² ўқиш.
 *
 * Энди: `queue/{driverId}` ёзилганда — фақат ТАРТИБГА таъсир қиладиган майдон ўзгарса — сервер
 * тартибни қайта ҳисоблаб БИТТА ҳужжатга ёзади:
 *   queue_positions/marshrut       { order: [driverId…], count, updatedAt }  ← ҳайдовчи тинглайди
 *   queue_positions/marshrut_meta  { basedOnReadTime, updatedAt }            ← фақат сервер
 * Тартиб ўзгармаган бўлса `marshrut` ҳужжатига ЁЗИЛМАЙДИ (тингловчиларга ортиқча ўқиш йўқ).
 *
 * 2) Маҳаллий такси навбати (`alone`) — худди шу ҳисоб (эга 2026-12-15, «ҳа, тузат», 4-тўлқин):
 *   queue_positions/alone / alone_meta — ҳайдовчи бош экрани (`driver_home_controller.dart`) энди
 *   бутун навбатни тингламайди, шу БИТТА ҳужжатни ўқийди. Ҳайдовчи иловаси сессияси `taxi_type`
 *   prefs'и ҳеч қаерда ёзилмайди → амалда ҳар доим `'alone'` (driver_home_controller `_loadSession`).
 *   Тартиб қоидаси ҳам АЙНАН бир хил (`QueueRepository.compareFairQueue`).
 *
 * Тартиб қоидаси ЎЗГАРМАДИ — ilova `QueueRepository.compareFairQueue` билан айнан бир хил (эга
 * 2026-12-15: ilova'даги иккинчи нусха `_compareFairQueueDocs` олиб ташланди — эски йўл ҳам шуни
 * ишлатади; йўловчи қидирув рўйхати тартиби ҳам шундан):
 *   queueEligibleAt ↑ (null охирида) → todayTrips ↑ → (todayRejects + todayTimeouts) ↑ →
 *   actualOnlineAt ↑ (null охирида) → onlineAt ↑ (null охирида) → doc id ↑ (Firestore сўров тартиби;
 *   ilova Dart `sort` ≤ 32 элементда барқарор — тенгларда сўров тартиби қолади).
 *
 * Параллел кириш/чиқиш: ҳар trigger сўровни ЎЗ вақтида ўқийди (`readTime`); натижа фақат
 * сақланганидан ЯНГИРОҚ бўлса ёзилади (meta ҳужжатида транзакция) — кечиккан эски ҳисоб янгисини
 * босиб кетмайди. Сўров транзакциядан ТАШҚАРИДА — `queue` ҳужжатлари қулфланмайди (dispatch
 * транзакциялари кутиб қолмасин).
 *
 * 3) Тартиб калитлари қўриқчиси (эга 2026-12-15, «тузат», 4-тўлқин) — rules тешиги:
 * `queue/{driverId}` update = `isOwner || isAdmin` — ҳайдовчи ўз `queueEligibleAt`, `todayTrips` …
 * калитларини ўзгартириб навбатда олдинга ўта оларди. Rules'да ҚАТЪИЙ ТАЪҚИҚ ҲОЗИР МУМКИН ЭМАС:
 * эски APK'лар бу калитларни ҳалол ёзади (goOnline/join/register — бир batch'да бошқа зарур
 * майдонлар билан; рад этилса онлайн/рўйхатдан ўтиш бутунлай бузилади). Шунинг учун ўтиш даври:
 * сервер ҲАЛОЛ клиент ёза олмайдиган қийматни зарарсизлантиради (рад этмайди):
 *   • `queueEligibleAt`, `actualOnlineAt` — шу ёзувда ўзгарган ва ёзув вақтидан
 *     CLOCK_SKEW_MS дан кўпроқ ОРТГА суриб ёзилган (ёки Timestamp эмас) → ёзув вақти
 *     (`serverTimestamp`). Ҳалол клиент «ҳозир»ни ёки келажакдаги режа вақтини ёзади.
 *   • `onlineAt` — фақат тури (Timestamp эмас → `serverTimestamp`). Ортга суриш ҲАЛОЛ: `join`
 *     қайта киришда бошқа ҳайдовчининг `onlineAt`идан 1 с кейин ёзади; калит энг охирги тенглик
 *     ажратувчиси (`actualOnlineAt` дан кейин), шу сабабли устунлик бермайди.
 *   • `todayTrips`, `todayRejects`, `todayTimeouts` — КАМАЙИШИ (ёки сон эмас) → олдинги қиймат
 *     тикланади. Истисно — ЯНГИ КУНДА қайта рўйхатдан ўтиш (`register` / `registerDriverSchedule`):
 *     шу ёзувнинг ўзида ЯНГИ `scheduleId`, у жадвал ҳужжати шу ҳайдовчиники ва ҳозиргина
 *     (RESET_WINDOW_MS) яратилган, ВА олдинги жадвал (`before.scheduleId`) йўқ ёки ОЛДИНГИ Тошкент
 *     кунида яратилган (`createTime` — сервер вақти). Эга 2026-12-15 («тузат»): ШУ КУНДА қайта рўйхат
 *     ҳисоблагичларни нолламайди — тикланади (`counterResetAllowed`; ilova нусхаси
 *     `lib/repositories/queue_daily_counters.dart`). Кунлик ноллаш учун алоҳида сервер иши ЙЎҚ — ноллаш
 *     фақат янги кун жадвали билан (ҳар кун қайта рўйхат) бўлади.
 * Тузатиш транзакцияда: қиймат шу орада бошқа ёзув билан алмашган бўлса тегилмайди; такрорий
 * event ҳеч нарса ўзгартирмайди (идемпотент). Тузатиш ёзуви ўзи қўриқчига тушмайди (цикл йўқ).
 *
 * Цикл ЙЎҚ: тартиб ҳисоби фақат `queue_positions/*` га ёзади (у ерда trigger йўқ). Қўриқчи `queue`
 * га фақат бузилган қийматни тузатиш учун ёзади; тузатилган қиймат кейинги чақирувда тоза.
 * Ҳужжат фақат КЎРСАТИШ учун: dispatch тартиби (йўловчи `findNextEligibleMarshrutDrivers`)
 * `queue` ҳужжатларидан ўқилади ва бу ерга боғлиқ эмас.
 *
 * Функция номи `onMarshrutQueueWrite` ўзгармади (deploy'да ўчириб-қайта яратиш бўлмасин).
 */

// Тошкент куни калити (YYYY-MM-DD, UTC+5, ёзги вақт йўқ) — мавжуд ёрдамчи (district_static_maps ҳам шуни ишлатади).
const { tashkentDay } = require('./realty_alerts');

const COL_QUEUE = 'queue';
const COL_POSITIONS = 'queue_positions';
const COL_SCHEDULES = 'schedules';
const MARSHRUT_DOC = 'marshrut';
const MARSHRUT_META_DOC = 'marshrut_meta';
const TAXI_TYPE = 'marshrut';
/** Ўрни серверда ҳисобланадиган навбатлар (ҳужжат: `queue_positions/<тур>`, `<тур>_meta`). */
const POSITION_TAXI_TYPES = Object.freeze(['marshrut', 'alone']);

/** Қўриқчи: ҳалол телефон соати/тармоқ кечикиши учун чидам (PROPOSED қиймат, эга тасдиғи). */
const CLOCK_SKEW_MS = 2 * 60 * 1000;
/** Қўриқчи: «янги жадвал» — ёзув вақтидан шунча олдин яратилган бўлса ҳам ҳисобланади. */
const RESET_WINDOW_MS = 5 * 60 * 1000;
const GUARD_TS_BACKDATE = Object.freeze(['queueEligibleAt', 'actualOnlineAt']);
const GUARD_TS_TYPE_ONLY = Object.freeze(['onlineAt']);
const GUARD_COUNTERS = Object.freeze(['todayTrips', 'todayRejects', 'todayTimeouts']);

/** Firestore Timestamp бўлса ўзи, бўлмаса null (Dart `as Timestamp?` нинг null шохи). */
function asTs(v) {
  return v && typeof v === 'object'
    && Number.isFinite(v.seconds) && Number.isFinite(v.nanoseconds) ? v : null;
}

/** Dart `_compareTs`: иккаласи null → 0; null охирида; кейин seconds, nanoseconds. */
function compareTs(a, b) {
  const x = asTs(a);
  const y = asTs(b);
  if (!x && !y) return 0;
  if (!x) return 1;
  if (!y) return -1;
  if (x.seconds !== y.seconds) return x.seconds < y.seconds ? -1 : 1;
  if (x.nanoseconds !== y.nanoseconds) return x.nanoseconds < y.nanoseconds ? -1 : 1;
  return 0;
}

function tsMillis(t) {
  return t.seconds * 1000 + Math.floor(t.nanoseconds / 1e6);
}

/** Dart `(x as num?)?.toInt() ?? 0`. */
function asInt(v) {
  return typeof v === 'number' && Number.isFinite(v) ? Math.trunc(v) : 0;
}

function isFiniteNumber(v) {
  return typeof v === 'number' && Number.isFinite(v);
}

function sign(n) {
  if (n < 0) return -1;
  return n > 0 ? 1 : 0;
}

/**
 * Адолатли навбат тартиби — `{ id, data }` жуфтлари учун.
 * Ilova: `queue_repository.dart` `compareFairQueue` (ягона нусха).
 */
function compareFairQueue(a, b) {
  const ad = (a && a.data) || {};
  const bd = (b && b.data) || {};
  let c = compareTs(ad.queueEligibleAt, bd.queueEligibleAt);
  if (c !== 0) return c;
  c = sign(asInt(ad.todayTrips) - asInt(bd.todayTrips));
  if (c !== 0) return c;
  c = sign((asInt(ad.todayRejects) + asInt(ad.todayTimeouts))
    - (asInt(bd.todayRejects) + asInt(bd.todayTimeouts)));
  if (c !== 0) return c;
  c = compareTs(ad.actualOnlineAt, bd.actualOnlineAt);
  if (c !== 0) return c;
  c = compareTs(ad.onlineAt, bd.onlineAt);
  if (c !== 0) return c;
  const ai = String((a && a.id) || '');
  const bi = String((b && b.id) || '');
  if (ai === bi) return 0;
  return ai < bi ? -1 : 1;
}

/** Навбат аъзоси: ilova сўрови `taxiType == <тур> && isActive == true` (айнан тенглик). */
function isMember(d, taxiType = TAXI_TYPE) {
  return !!d && d.taxiType === taxiType && d.isActive === true;
}

/**
 * Ёзув шу турдаги навбат тартибига таъсир қиладими. Heartbeat (lat/lng/lastSeenAt), ўрин, streak
 * каби майдонлар — йўқ: trigger ҳеч нарса ўқимасдан чиқади (эски APK ҳар 30 с `queue` га ёзаверади).
 */
function isOrderRelevantChange(before, after, taxiType = TAXI_TYPE) {
  const was = isMember(before, taxiType);
  const is = isMember(after, taxiType);
  if (!was && !is) return false;
  if (was !== is) return true;
  return compareFairQueue({ id: '', data: before }, { id: '', data: after }) !== 0;
}

/** Шу ёзувдан кейин қайта ҳисобланиши керак бўлган навбат турлари (тур алмашса — иккаласи). */
function orderRelevantTypes(before, after) {
  return POSITION_TAXI_TYPES.filter((t) => isOrderRelevantChange(before, after, t));
}

function sameOrder(prev, next) {
  if (!Array.isArray(prev) || prev.length !== next.length) return false;
  for (let i = 0; i < next.length; i++) {
    if (prev[i] !== next[i]) return false;
  }
  return true;
}

/**
 * Фаол навбатни ўқиб (N ўқиш), тартибни `queue_positions/<taxiType>` га ёзади.
 * Қайта чақирув хавфсиз (идемпотент): ҳар доим жорий ҳолатдан тўлиқ қайта ҳисобланади.
 * Қайтаради: { result: 'written' | 'unchanged' | 'stale_skip', count }.
 */
async function recomputeQueueOrder({ db, admin, taxiType }) {
  if (!POSITION_TAXI_TYPES.includes(taxiType)) {
    throw new Error(`QUEUE_ORDER_UNSUPPORTED_TYPE:${taxiType}`);
  }
  const snap = await db.collection(COL_QUEUE)
    .where('taxiType', '==', taxiType)
    .where('isActive', '==', true)
    .get();
  const order = snap.docs
    .map((d) => ({ id: d.id, data: d.data() }))
    .sort(compareFairQueue)
    .map((e) => e.id);
  const readTime = asTs(snap.readTime) || admin.firestore.Timestamp.now();

  const col = db.collection(COL_POSITIONS);
  const stateRef = col.doc(taxiType);
  const metaRef = col.doc(`${taxiType}_meta`);
  const { FieldValue } = admin.firestore;

  return db.runTransaction(async (tx) => {
    const [stateSnap, metaSnap] = await tx.getAll(stateRef, metaRef);
    const last = metaSnap.exists ? metaSnap.get('basedOnReadTime') : null;
    if (asTs(last) && compareTs(last, readTime) >= 0) {
      // Бошқа trigger янгироқ ҳолатни аллақачон ёзган — эскисини ёзмаймиз.
      return { result: 'stale_skip', count: order.length };
    }
    tx.set(metaRef, { basedOnReadTime: readTime, updatedAt: FieldValue.serverTimestamp() });
    const prev = stateSnap.exists ? stateSnap.get('order') : null;
    if (sameOrder(prev, order)) return { result: 'unchanged', count: order.length };
    tx.set(stateRef, { order, count: order.length, updatedAt: FieldValue.serverTimestamp() });
    return { result: 'written', count: order.length };
  });
}

/** 3-тўлқин номи сақланди (тестлар ва чақирувлар). */
function recomputeMarshrutQueueOrder({ db, admin }) {
  return recomputeQueueOrder({ db, admin, taxiType: TAXI_TYPE });
}

// ─── Тартиб калитлари қўриқчиси ─────────────────────────────────────────────

/** Иккала қиймат бир хилми (Timestamp — вақт бўйича; бошқалар — қиймат бўйича). */
function sameValue(a, b) {
  if (a === b) return true;
  const x = asTs(a);
  const y = asTs(b);
  if (x || y) return !!x && !!y && compareTs(x, y) === 0;
  if (a === undefined || b === undefined || a === null || b === null) return false;
  if (typeof a === 'object' && typeof b === 'object') {
    try {
      return JSON.stringify(a) === JSON.stringify(b);
    } catch (_) {
      return false;
    }
  }
  return false;
}

/**
 * Ёзув вақти (сервер commit вақти): `change.after.updateTime`; бўлмаса event вақти; охири — ҳозир.
 */
function commitMillis(change, context) {
  const ut = change && change.after && change.after.updateTime;
  if (asTs(ut)) return tsMillis(ut);
  const ev = context && context.timestamp ? Date.parse(context.timestamp) : NaN;
  return Number.isFinite(ev) ? ev : Date.now();
}

/**
 * Ҳалол клиент ёза олмайдиган тартиб калитларини топади (СОФ функция, ўқишсиз).
 * Қайтаради: null (ҳаммаси жойида) ёки
 *   { timestamps: [майдон], counters: [майдон], decreased: [майдон], reasons: { майдон: сабаб } }
 * `decreased` — камайган ҳисоблагичлар: қайта рўйхатдан ўтиш эмаслиги ҳали текширилмаган.
 */
function detectSortKeyTamper(before, after, commitMs) {
  if (!after) return null;
  const b = before || {};
  const timestamps = [];
  const counters = [];
  const decreased = [];
  const reasons = {};

  for (const f of GUARD_TS_BACKDATE) {
    const v = after[f];
    if (v === undefined || v === null || sameValue(v, b[f])) continue;
    const t = asTs(v);
    if (!t) {
      timestamps.push(f);
      reasons[f] = 'type';
    } else if (tsMillis(t) < commitMs - CLOCK_SKEW_MS) {
      timestamps.push(f);
      reasons[f] = 'backdated';
    }
  }
  for (const f of GUARD_TS_TYPE_ONLY) {
    const v = after[f];
    if (v === undefined || v === null || sameValue(v, b[f])) continue;
    if (!asTs(v)) {
      timestamps.push(f);
      reasons[f] = 'type';
    }
  }
  for (const f of GUARD_COUNTERS) {
    const v = after[f];
    if (sameValue(v, b[f])) continue;
    if (v !== undefined && v !== null && !isFiniteNumber(v)) {
      counters.push(f);
      reasons[f] = 'type';
    } else if (isFiniteNumber(v) && v < 0) {
      // Эга 2026-12-15: манфий ҳисоблагич ҳеч қачон ҳалол эмас (rules patch ҳам рад этади) —
      // create'да (олдинги йўқ) «камайиш» бўлмагани учун аввал ўтиб кетарди; ҳар доим тикланади.
      counters.push(f);
      reasons[f] = 'negative';
    } else if (asInt(v) < asInt(b[f])) {
      decreased.push(f);
      reasons[f] = 'decrease';
    }
  }
  if (!timestamps.length && !counters.length && !decreased.length) return null;
  return { timestamps, counters, decreased, reasons };
}

function phoneDigits(v) {
  return String(v || '').replace(/\D/g, '');
}

/** Бир телефонми: рақамлар тенг ёки охирги 9 рақам тенг (998 префиксли/префикссиз). */
function sameDriverId(a, b) {
  const x = phoneDigits(a);
  const y = phoneDigits(b);
  if (!x || !y) return false;
  if (x === y) return true;
  return x.length >= 9 && y.length >= 9 && x.slice(-9) === y.slice(-9);
}

/** Клиент ёзган `scheduleId` ҳужжат ID сифатида яроқлими (`doc()` хато бермасин — қўриқчи йиқилмасин). */
function isValidDocId(id) {
  return typeof id === 'string' && id.length > 0 && id.length <= 1500 && !id.includes('/')
    && id !== '.' && id !== '..' && !/^__.*__$/.test(id);
}

/** Жадвал snapshot'идан қоида учун керакли қисм (ёки null — йўқ). */
function scheduleFacts(snap) {
  if (!snap || !snap.exists) return null;
  const ct = asTs(snap.createTime);
  return { driverId: (snap.data() || {}).driverId, createMs: ct ? tsMillis(ct) : null };
}

/**
 * Ҳисоблагичлар камайиши (нолланиши) қабул қилинадими — СОФ қоида (ўқишсиз, тестланади).
 * Эга 2026-12-15 («тузат»): ноллаш ФАҚАТ ЯНГИ Тошкент кунида қайта рўйхатдан ўтишда:
 *   1) шу ёзувда `scheduleId` ЯНГИ қийматга алмашган ([next] — шу ҳайдовчиники, ҳозиргина —
 *      RESET_WINDOW_MS — яратилган; `register` / `registerDriverSchedule` шу batch'да яратади);
 *   2) олдинги ҳисоблагичлар ЎТГАН кунники: олдинги жадвал ([prev], `before.scheduleId`) йўқ
 *      (эски/ўчирилган ҳужжат — ҳалол ҳайдовчи абадий орқада қолмасин), ёки у commit'нинг Тошкент
 *      кунидан ОЛДИНГИ кунда яратилган. Шу кунда яратилган бўлса — шу кунда қайта рўйхат → нолланмайди.
 * Вақтлар — фақат сервер (`createTime`); жадвалнинг `createdAt`/`date` майдонлари клиентники.
 * Ilova нусхаси: `lib/repositories/queue_daily_counters.dart` (`schedules.createdAt` = serverTimestamp,
 * ҳалол ёзувда `createTime` билан тенг) — қоида ўзгарса иккаласи БИРГА ўзгарсин.
 * [next], [prev]: `scheduleFacts` натижаси ёки null.
 */
function counterResetAllowed({ driverId, next, prev, commitMs }) {
  if (!next || !sameDriverId(next.driverId, driverId)) return false;
  if (!Number.isFinite(next.createMs)) return false;
  if (next.createMs < commitMs - RESET_WINDOW_MS || next.createMs > commitMs + 60 * 1000) return false;
  if (!prev || !Number.isFinite(prev.createMs)) return true;
  return tashkentDay(prev.createMs) < tashkentDay(commitMs);
}

/**
 * Ҳисоблагичлар камайиши — мавжуд ҳалол йўлми (ЯНГИ кунда қайта рўйхат, [counterResetAllowed]).
 * 1 ўқиш (getAll: янги + олдинги жадвал) — фақат камайиш бўлганда (кам учрайди).
 */
async function isFreshOwnScheduleReset({ db, driverId, before, after, commitMs }) {
  const next = String((after && after.scheduleId) || '');
  const prev = String((before && before.scheduleId) || '');
  if (!next || next === prev || !isValidDocId(next)) return false;
  const col = db.collection(COL_SCHEDULES);
  const refs = [col.doc(next)];
  // Яроқсиз олдинги ID (масалан '/' бор) — йўқ жадвал каби (ўқиб бўлмайди).
  if (isValidDocId(prev)) refs.push(col.doc(prev));
  const snaps = await db.getAll(...refs);
  return counterResetAllowed({
    driverId,
    next: scheduleFacts(snaps[0]),
    prev: snaps.length > 1 ? scheduleFacts(snaps[1]) : null,
    commitMs,
  });
}

/**
 * Камайган ҳисоблагичлар учун истиснони текширади; якуний режа ёки null.
 * Қайтаради: { timestamps, counters, reasons, resetAccepted }.
 */
async function resolveSortKeyPlan({ db, driverId, before, after, commitMs, plan }) {
  let counters = plan.counters.slice();
  let resetAccepted = false;
  if (plan.decreased.length) {
    resetAccepted = await isFreshOwnScheduleReset({ db, driverId, before, after, commitMs });
    if (!resetAccepted) counters = counters.concat(plan.decreased);
  }
  return { timestamps: plan.timestamps.slice(), counters, reasons: plan.reasons, resetAccepted };
}

/**
 * Бузилган калитларни транзакцияда тузатади. Идемпотент:
 *   • вақт — фақат жорий қиймат ҳали ўша бузилган қиймат бўлса (шу орада бошқа ёзув алмаштирган
 *     бўлса — у ёзувни ўз trigger'и текширади) → `serverTimestamp()` (тузатиш ёзуви вақти);
 *   • ҳисоблагич — `max(жорий, олдинги)`; жадвал шу орада алмашган бўлса (қайта рўйхат) — тегилмайди.
 * Қайтаради: { result: 'corrected' | 'superseded' | 'gone', fields }.
 */
async function neutraliseSortKeys({ db, admin, ref, before, after, plan }) {
  const { FieldValue } = admin.firestore;
  const b = before || {};
  return db.runTransaction(async (tx) => {
    const cur = await tx.get(ref);
    if (!cur.exists) return { result: 'gone', fields: [] };
    const c = cur.data() || {};
    const patch = {};
    for (const f of plan.timestamps) {
      if (sameValue(c[f], after[f])) patch[f] = FieldValue.serverTimestamp();
    }
    if (plan.counters.length
        && String(c.scheduleId || '') === String(after.scheduleId || '')) {
      for (const f of plan.counters) {
        const target = Math.max(asInt(c[f]), asInt(b[f]));
        if (!(isFiniteNumber(c[f]) && c[f] === target)) patch[f] = target;
      }
    }
    const fields = Object.keys(patch);
    if (!fields.length) return { result: 'superseded', fields };
    tx.update(ref, patch);
    return { result: 'corrected', fields };
  });
}

function tail(id) {
  const s = String(id || '');
  return s.length > 4 ? s.slice(-4) : s;
}

function attachMarshrutQueuePosition(exportsObj, { functions, db, admin, fnCaps }) {
  // 1-авлод Firestore trigger, maxInstances = fnCaps.TRIGGER. Retry ЁҚИҚ (failurePolicy йўқ):
  // хатода кейинги тартиб ўзгариши тузатади; доимий хатода чексиз қайта уриниш бўлмасин.
  exportsObj.onMarshrutQueueWrite = functions.runWith(fnCaps.trigger()).firestore
    .document(`${COL_QUEUE}/{driverId}`)
    .onWrite(async (change, context) => {
      const before = change.before && change.before.exists ? change.before.data() : null;
      const after = change.after && change.after.exists ? change.after.data() : null;
      const driverId = String((context && context.params && context.params.driverId) || '');
      const driverTail = tail(driverId);
      const eventId = (context && context.eventId) || '';

      // ── Қўриқчи (эга 2026-12-15) — ўқишсиз текширув; бузилган бўлсагина 1–2 ўқиш ──
      const commitMs = commitMillis(change, context);
      const found = detectSortKeyTamper(before, after, commitMs);
      if (found && driverId) {
        const g0 = Date.now();
        try {
          const plan = await resolveSortKeyPlan({ db, driverId, before, after, commitMs, plan: found });
          if (plan.timestamps.length || plan.counters.length) {
            const r = await neutraliseSortKeys({
              db, admin, ref: db.collection(COL_QUEUE).doc(driverId), before, after, plan,
            });
            console.warn(JSON.stringify({
              action: 'queue_sort_key_guard',
              eventId,
              driverTail,
              result: r.result,
              fields: r.fields,
              reasons: plan.reasons,
              durationMs: Date.now() - g0,
            }));
            // Тузатиш ёзуви trigger'ни яна чақиради — тартиб ўша ерда тоза қийматдан ҳисобланади.
            if (r.result === 'corrected') return null;
          }
        } catch (e) {
          console.error(JSON.stringify({
            action: 'queue_sort_key_guard',
            eventId,
            driverTail,
            result: 'error',
            errorCode: 'QUEUE_SORT_KEY_GUARD_FAILED',
            message: String((e && e.message) || e).slice(0, 200),
            durationMs: Date.now() - g0,
          }));
        }
      }

      // ── Ўрин ҳисоби (фақат тартибга таъсир қилган турлар) ──
      for (const taxiType of orderRelevantTypes(before, after)) {
        const t0 = Date.now();
        try {
          const r = await recomputeQueueOrder({ db, admin, taxiType });
          console.log(JSON.stringify({
            action: `${taxiType}_queue_order`,
            eventId,
            driverTail,
            result: r.result,
            count: r.count,
            durationMs: Date.now() - t0,
          }));
        } catch (e) {
          console.error(JSON.stringify({
            action: `${taxiType}_queue_order`,
            eventId,
            driverTail,
            result: 'error',
            // marshrut: 3-тўлқиндаги код сақланди (`MARSHRUT_QUEUE_ORDER_FAILED`).
            errorCode: `${taxiType.toUpperCase()}_QUEUE_ORDER_FAILED`,
            message: String((e && e.message) || e).slice(0, 200),
            durationMs: Date.now() - t0,
          }));
        }
      }
      return null;
    });
}

module.exports = {
  CLOCK_SKEW_MS,
  COL_POSITIONS,
  MARSHRUT_DOC,
  MARSHRUT_META_DOC,
  POSITION_TAXI_TYPES,
  RESET_WINDOW_MS,
  attachMarshrutQueuePosition,
  compareFairQueue,
  counterResetAllowed,
  detectSortKeyTamper,
  isOrderRelevantChange,
  neutraliseSortKeys,
  orderRelevantTypes,
  recomputeMarshrutQueueOrder,
  recomputeQueueOrder,
  resolveSortKeyPlan,
};
