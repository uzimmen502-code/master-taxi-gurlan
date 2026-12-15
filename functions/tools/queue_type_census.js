/**
 * `queue` майдон ТУРЛАРИ санови — ФАҚАТ ЎҚИШ (эга 2026-12-15, «ҳа, тузат»).
 *
 * Мақсад: `queue_type_validation_rules.patch` (репо илдизида) якунланишидан олдин жонли маълумотда
 * қайси майдон қандай турда сақланганини билиш — rules ҳалол (эски APK) ёзувини рад этмасин, ва ЭСКИ
 * APK йўловчи иловасини йиқитадиган ҳужжатлар борми (rules эски маълумотни тузатмайди).
 *
 * ЧИҚИШ — фақат СОНЛАР, ТУР НОМЛАРИ ва МАЙДОН НОМЛАРИ. Қиймат, телефон, ID, исм — ЧИҚМАЙДИ.
 * Ҳеч нарса ЁЗИЛМАЙДИ (ёзув API'си чақирилмайди; backup ҳам йўқ).
 *
 * Бўлимлар:
 *  1. queue: жами / фаол; taxiType маълум тўпламдами (сони); ҳар майдон → тур → сон.
 *  2. Rules patch қоидаси бўйича «ёзилса рад этиладиган» қийматлар сони (майдон → сабаб → сон).
 *  3. ЭСКИ парсер (`QueueEntry.fromDoc`, ilova c80b7153) йиқиладиган ҳужжатлар сони (жами / фаол marshrut).
 *  4. stops: элемент турлари, узунлик гуруҳлари (0, 1–4, 5–8, 9–16, 17–32, >32).
 *  5. Номаълум (рўйхатда йўқ) майдон НОМЛАРИ → сон.
 *  6. schedules (isActive == true): `join` queue'га кўчирадиган майдонлар турлари.
 *
 *   node functions/tools/queue_type_census.js --project <id>
 *   Эмулятор: $env:FIRESTORE_EMULATOR_HOST="127.0.0.1:<port>"; node … --project demo-xxx
 *   Production — Admin SDK (ADC, `gcloud auth application-default login`), фақат ўқиш ҳуқуқи етарли.
 *
 * Қиймат (тахмин): ўқиш = queue ҳужжатлари сони + фаол schedules сони (300 тадан саҳифа).
 */
'use strict';

const PAGE = 300;

/** Rules patch билан БИР ХИЛ жадвал (иккаласи бирга ўзгарсин). kind: str | num | numNull | ts | stops. */
const VALIDATED = Object.freeze({
  driverName: 'str', driverPhone: 'str', car: 'str', plate: 'str', from: 'str', to: 'str',
  direction: 'str', taxiType: 'str', scheduleId: 'str',
  seatsLeft: 'num', price: 'num', todayTrips: 'num', todayRejects: 'num', todayTimeouts: 'num',
  lat: 'numNull', lng: 'numNull',
  onlineAt: 'ts', plannedStartAt: 'ts', actualOnlineAt: 'ts', queueEligibleAt: 'ts', expiresAt: 'ts',
  stops: 'stops',
});
const NON_NEGATIVE = Object.freeze(['todayTrips', 'todayRejects', 'todayTimeouts']);
const STR_TOTAL_MAX = 2000;
const STOPS_MAX = 32;

/** Rules текширмайдиган, лекин кодда ёзиладиган/ўқиладиган маълум майдонлар (номаълумдан ажратиш учун). */
const KNOWN_OTHER = Object.freeze([
  'driverId', 'seats', 'date', 'startTime', 'isActive', 'dispatchTimeoutStreak', 'dispatchTimeoutCount',
  'dispatchRejectCount', 'autoPausedReason', 'autoPausedAt', 'reactivatedAt', 'updatedAt', 'lastSeenAt',
  'lastAcceptedAt', 'lastRejectedAt', 'lastTimeoutAt', 'revokedAt', 'revokedReason',
]);
const KNOWN_TAXI_TYPES = Object.freeze(['marshrut', 'alone', 'local', 'intercity']);

/** Эски парсер (`QueueEntry.fromDoc`, c80b7153): майдон → йиқилмайдиган турлар. */
const OLD_PARSER = Object.freeze({
  driverName: 'str', driverPhone: 'str', car: 'str', plate: 'str', from: 'str', to: 'str',
  direction: 'str', taxiType: 'str', scheduleId: 'str',
  seatsLeft: 'int', price: 'int', todayTrips: 'int', todayRejects: 'int', todayTimeouts: 'int',
  lat: 'dbl', lng: 'dbl',
  onlineAt: 'ts', plannedStartAt: 'ts', actualOnlineAt: 'ts', queueEligibleAt: 'ts', expiresAt: 'ts',
  stops: 'strList',
});

/** `join` (queue_repository.dart) schedules'дан queue'га кўчирадиган майдонлар. */
const SCHEDULE_COPIED = Object.freeze({
  from: 'str', to: 'str', seats: 'num', seatsLeft: 'num', plannedStartAt: 'ts',
  todayTrips: 'num', todayRejects: 'num', todayTimeouts: 'num',
});

function isTimestamp(v) {
  return !!v && typeof v === 'object' && typeof v.toMillis === 'function'
    && Number.isFinite(v.seconds) && Number.isFinite(v.nanoseconds);
}

/** Қиймат тури номи (қийматнинг ўзи эмас). */
function typeName(v) {
  if (v === undefined) return 'absent';
  if (v === null) return 'null';
  if (typeof v === 'string') return 'string';
  if (typeof v === 'boolean') return 'bool';
  if (typeof v === 'number') {
    if (!Number.isFinite(v)) return 'number_non_finite';
    return Number.isInteger(v) ? 'number_integral' : 'number_fraction';
  }
  if (Array.isArray(v)) return 'list';
  if (isTimestamp(v)) return 'timestamp';
  if (Buffer.isBuffer(v) || (v && typeof v === 'object' && v.constructor && v.constructor.name === 'Bytes')) return 'bytes';
  if (v && typeof v === 'object' && typeof v.latitude === 'number' && typeof v.longitude === 'number') return 'geopoint';
  if (v && typeof v === 'object' && typeof v.path === 'string' && typeof v.firestore === 'object') return 'reference';
  if (v && typeof v === 'object') return 'map';
  return typeof v;
}

/**
 * Rules patch қоидаси бу қийматни (ўзгарган майдон сифатида ёзилса) рад этадими. null — ўтади, акс ҳолда сабаб.
 * Майдон йўқлиги (absent) — ҳар доим ўтади.
 */
function ruleViolation(field, v) {
  const kind = VALIDATED[field];
  if (!kind || v === undefined) return null;
  switch (kind) {
    case 'str':
      if (typeof v !== 'string') return v === null ? 'null' : 'wrong_type';
      return null;
    case 'num':
    case 'numNull':
      if (v === null) return kind === 'numNull' ? null : 'null';
      if (typeof v !== 'number') return 'wrong_type';
      if (!Number.isFinite(v)) return 'non_finite';
      if (NON_NEGATIVE.includes(field) && v < 0) return 'negative';
      return null;
    case 'ts':
      if (v === null) return 'null';
      return isTimestamp(v) ? null : 'wrong_type';
    case 'stops':
      if (v === null) return 'null';
      if (!Array.isArray(v)) return 'wrong_type';
      if (v.length > STOPS_MAX) return 'too_many';
      if (v.some((e) => typeof e !== 'string')) return 'non_string_element';
      return null;
    default:
      return null;
  }
}

/** Эски парсер шу қийматда йиқиладими (true — йиқилади). */
function oldParserCrashes(field, v) {
  const kind = OLD_PARSER[field];
  if (!kind || v === undefined || v === null) return false;
  switch (kind) {
    case 'str': return typeof v !== 'string';
    case 'int': return typeof v !== 'number' || !Number.isFinite(v); // toInt() NaN/Infinity'да хато
    case 'dbl': return typeof v !== 'number';
    case 'ts': return !isTimestamp(v);
    case 'strList': return !Array.isArray(v) || v.some((e) => typeof e !== 'string');
    default: return false;
  }
}

function stopsBucket(len) {
  if (len === 0) return '0';
  if (len <= 4) return '1-4';
  if (len <= 8) return '5-8';
  if (len <= 16) return '9-16';
  if (len <= STOPS_MAX) return `17-${STOPS_MAX}`;
  return `>${STOPS_MAX}`;
}

function inc(obj, ...keys) {
  let o = obj;
  for (let i = 0; i < keys.length - 1; i++) o = (o[keys[i]] = o[keys[i]] || {});
  const k = keys[keys.length - 1];
  o[k] = (o[k] || 0) + 1;
}

function newQueueStats() {
  return {
    total: 0, active: 0, activeMarshrut: 0,
    taxiType: { known: 0, other: 0, missing: 0 },
    fieldTypes: {}, ruleViolations: {}, strTotalOverMax: 0,
    oldParserCrash: { docs: 0, activeMarshrutDocs: 0, byField: {} },
    stops: { elementTypes: {}, lengthBuckets: {} },
    unknownFields: {},
  };
}

/** Битта queue ҳужжатини статистикага қўшади (СОФ — тестланади). */
function addQueueDoc(stats, data) {
  const d = data || {};
  stats.total += 1;
  const active = d.isActive === true;
  if (active) stats.active += 1;
  const activeMarshrut = active && d.taxiType === 'marshrut';
  if (activeMarshrut) stats.activeMarshrut += 1;
  if (d.taxiType === undefined) stats.taxiType.missing += 1;
  else if (KNOWN_TAXI_TYPES.includes(d.taxiType)) stats.taxiType.known += 1;
  else stats.taxiType.other += 1;

  let strTotal = 0;
  for (const f of Object.keys(VALIDATED)) {
    const v = d[f];
    inc(stats.fieldTypes, f, typeName(v));
    const why = ruleViolation(f, v);
    if (why) inc(stats.ruleViolations, f, why);
    if (VALIDATED[f] === 'str' && typeof v === 'string') strTotal += v.length;
  }
  if (strTotal > STR_TOTAL_MAX) stats.strTotalOverMax += 1;
  for (const f of KNOWN_OTHER) inc(stats.fieldTypes, f, typeName(d[f]));

  const crashFields = Object.keys(OLD_PARSER).filter((f) => oldParserCrashes(f, d[f]));
  if (crashFields.length) {
    stats.oldParserCrash.docs += 1;
    if (activeMarshrut) stats.oldParserCrash.activeMarshrutDocs += 1;
    for (const f of crashFields) inc(stats.oldParserCrash.byField, f);
  }

  if (Array.isArray(d.stops)) {
    inc(stats.stops.lengthBuckets, stopsBucket(d.stops.length));
    for (const e of d.stops) inc(stats.stops.elementTypes, typeName(e));
  }

  for (const f of Object.keys(d)) {
    if (!(f in VALIDATED) && !KNOWN_OTHER.includes(f)) inc(stats.unknownFields, f);
  }
  return stats;
}

function newScheduleStats() {
  return { activeTotal: 0, fieldTypes: {}, ruleViolations: {} };
}

/** Фаол schedules ҳужжати — `join` кўчирадиган майдонлар (СОФ). */
function addScheduleDoc(stats, data) {
  const d = data || {};
  stats.activeTotal += 1;
  for (const f of Object.keys(SCHEDULE_COPIED)) {
    const v = d[f];
    inc(stats.fieldTypes, f, typeName(v));
    // join: `data['x'] ?? <default>` — null/absent → default; бошқа тур queue'га ўтади → rules.
    if (v === undefined || v === null) continue;
    const kind = SCHEDULE_COPIED[f];
    let why = null;
    if (kind === 'str' && typeof v !== 'string') why = 'wrong_type';
    if (kind === 'num') {
      if (typeof v !== 'number') why = 'wrong_type';
      else if (!Number.isFinite(v)) why = 'non_finite';
      else if (NON_NEGATIVE.includes(f) && v < 0) why = 'negative';
    }
    if (kind === 'ts' && !isTimestamp(v)) why = 'wrong_type';
    if (why) inc(stats.ruleViolations, f, why);
  }
  return stats;
}

function parseArgs(argv) {
  const i = argv.indexOf('--project');
  return { project: i >= 0 && argv[i + 1] && !argv[i + 1].startsWith('--') ? argv[i + 1] : '' };
}

function initDb(project) {
  const admin = require('firebase-admin');
  if (!admin.apps.length) {
    if (process.env.FIRESTORE_EMULATOR_HOST) admin.initializeApp({ projectId: project });
    else admin.initializeApp({ projectId: project, credential: admin.credential.applicationDefault() });
  }
  return { admin, db: admin.firestore() };
}

async function scan(query, admin, onDoc) {
  let last = null;
  let pages = 0;
  for (;;) {
    let q = query.orderBy(admin.firestore.FieldPath.documentId()).limit(PAGE);
    if (last) q = q.startAfter(last);
    const snap = await q.get();
    if (snap.empty) break;
    for (const doc of snap.docs) onDoc(doc.data());
    last = snap.docs[snap.docs.length - 1];
    pages += 1;
    process.stderr.write(`  … ${pages} саҳифа\n`);
    if (snap.size < PAGE) break;
  }
}

async function main() {
  const { project } = parseArgs(process.argv.slice(2));
  if (!project) {
    console.error('--project <id> мажбурий');
    process.exit(2);
  }
  const { admin, db } = initDb(project);
  const t0 = Date.now();
  const q = newQueueStats();
  await scan(db.collection('queue'), admin, (d) => addQueueDoc(q, d));
  const s = newScheduleStats();
  await scan(db.collection('schedules').where('isActive', '==', true), admin, (d) => addScheduleDoc(s, d));
  console.log(JSON.stringify({
    action: 'queue_type_census',
    project,
    readOnly: true,
    rulesDraft: { strTotalMax: STR_TOTAL_MAX, stopsMax: STOPS_MAX, nonNegative: NON_NEGATIVE, nullAllowed: ['lat', 'lng'] },
    queue: q,
    schedulesActive: s,
    durationMs: Date.now() - t0,
  }, null, 2));
}

module.exports = { addQueueDoc, addScheduleDoc, newQueueStats, newScheduleStats, oldParserCrashes, ruleViolation, typeName };

if (require.main === module) {
  main().catch((e) => {
    console.error(JSON.stringify({ action: 'queue_type_census', result: 'error', message: String((e && e.message) || e).slice(0, 300) }));
    process.exit(1);
  });
}
