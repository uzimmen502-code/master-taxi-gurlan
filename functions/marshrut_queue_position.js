'use strict';

/**
 * Marshrut навбатидаги ўрин — СЕРВЕРДА ҳисобланади (эга 2026-12-15, «тузат», 3-тўлқин).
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
 * Тартиб қоидаси ЎЗГАРМАДИ — ilova `_compareFairQueueDocs` билан айнан бир хил:
 *   queueEligibleAt ↑ (null охирида) → todayTrips ↑ → (todayRejects + todayTimeouts) ↑ →
 *   actualOnlineAt ↑ (null охирида) → onlineAt ↑ (null охирида) → doc id ↑ (Firestore сўров тартиби;
 *   ilova Dart `sort` ≤ 32 элементда барқарор — тенгларда сўров тартиби қолади).
 *
 * Параллел кириш/чиқиш: ҳар trigger сўровни ЎЗ вақтида ўқийди (`readTime`); натижа фақат
 * сақланганидан ЯНГИРОҚ бўлса ёзилади (meta ҳужжатида транзакция) — кечиккан эски ҳисоб янгисини
 * босиб кетмайди. Сўров транзакциядан ТАШҚАРИДА — `queue` ҳужжатлари қулфланмайди (dispatch
 * транзакциялари кутиб қолмасин).
 *
 * Цикл ЙЎҚ: бу trigger фақат `queue_positions/*` га ёзади (у ерда trigger йўқ), `queue` га ЁЗМАЙДИ.
 * Ҳужжат фақат КЎРСАТИШ учун: dispatch тартиби (йўловчи `findNextEligibleMarshrutDrivers`)
 * `queue` ҳужжатларидан ўқилади ва бу ерга боғлиқ эмас.
 */

const COL_QUEUE = 'queue';
const COL_POSITIONS = 'queue_positions';
const MARSHRUT_DOC = 'marshrut';
const MARSHRUT_META_DOC = 'marshrut_meta';
const TAXI_TYPE = 'marshrut';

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

/** Dart `(x as num?)?.toInt() ?? 0`. */
function asInt(v) {
  return typeof v === 'number' && Number.isFinite(v) ? Math.trunc(v) : 0;
}

function sign(n) {
  if (n < 0) return -1;
  return n > 0 ? 1 : 0;
}

/**
 * Адолатли навбат тартиби — `{ id, data }` жуфтлари учун.
 * Ilova: `marshrut_driver_repository.dart` `_compareFairQueueDocs`.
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

/** Навбат аъзоси: ilova сўрови `taxiType == 'marshrut' && isActive == true` (айнан тенглик). */
function isMember(d) {
  return !!d && d.taxiType === TAXI_TYPE && d.isActive === true;
}

/**
 * Ёзув тартибга таъсир қиладими. Heartbeat (lat/lng/lastSeenAt), ўрин, streak каби майдонлар
 * — йўқ: trigger ҳеч нарса ўқимасдан чиқади (эски APK ҳар 30 с `queue` га ёзаверади).
 */
function isOrderRelevantChange(before, after) {
  const was = isMember(before);
  const is = isMember(after);
  if (!was && !is) return false;
  if (was !== is) return true;
  return compareFairQueue({ id: '', data: before }, { id: '', data: after }) !== 0;
}

function sameOrder(prev, next) {
  if (!Array.isArray(prev) || prev.length !== next.length) return false;
  for (let i = 0; i < next.length; i++) {
    if (prev[i] !== next[i]) return false;
  }
  return true;
}

/**
 * Фаол marshrut навбатини ўқиб (N ўқиш), тартибни `queue_positions/marshrut` га ёзади.
 * Қайта чақирув хавфсиз (идемпотент): ҳар доим жорий ҳолатдан тўлиқ қайта ҳисобланади.
 * Қайтаради: { result: 'written' | 'unchanged' | 'stale_skip', count }.
 */
async function recomputeMarshrutQueueOrder({ db, admin }) {
  const snap = await db.collection(COL_QUEUE)
    .where('taxiType', '==', TAXI_TYPE)
    .where('isActive', '==', true)
    .get();
  const order = snap.docs
    .map((d) => ({ id: d.id, data: d.data() }))
    .sort(compareFairQueue)
    .map((e) => e.id);
  const readTime = asTs(snap.readTime) || admin.firestore.Timestamp.now();

  const col = db.collection(COL_POSITIONS);
  const stateRef = col.doc(MARSHRUT_DOC);
  const metaRef = col.doc(MARSHRUT_META_DOC);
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
      if (!isOrderRelevantChange(before, after)) return null;

      const t0 = Date.now();
      const driverTail = tail(context && context.params && context.params.driverId);
      try {
        const r = await recomputeMarshrutQueueOrder({ db, admin });
        console.log(JSON.stringify({
          action: 'marshrut_queue_order',
          eventId: (context && context.eventId) || '',
          driverTail,
          result: r.result,
          count: r.count,
          durationMs: Date.now() - t0,
        }));
      } catch (e) {
        console.error(JSON.stringify({
          action: 'marshrut_queue_order',
          eventId: (context && context.eventId) || '',
          driverTail,
          result: 'error',
          errorCode: 'MARSHRUT_QUEUE_ORDER_FAILED',
          message: String((e && e.message) || e).slice(0, 200),
          durationMs: Date.now() - t0,
        }));
      }
      return null;
    });
}

module.exports = {
  COL_POSITIONS,
  MARSHRUT_DOC,
  MARSHRUT_META_DOC,
  attachMarshrutQueuePosition,
  compareFairQueue,
  isOrderRelevantChange,
  recomputeMarshrutQueueOrder,
};
