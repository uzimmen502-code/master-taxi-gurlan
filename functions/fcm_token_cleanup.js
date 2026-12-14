'use strict';

/**
 * ЎЛИК FCM ТОКЕНЛАРИНИ ТОЗАЛАШ (эга 2026-12-14 «қўш»).
 *
 * Муаммо: push юборилганда токен ўлик бўлса (илова ўчирилган, қайта
 * ўрнатилган, маълумоти тозаланган), хато фақат логга ёзилиб ютиларди —
 * токен базада абадий қоларди ва ҳар кейинги хабар бекорга юборишга уринарди.
 *
 * Токен қаерда (репо бўйича текширилган, 2026-12-14):
 *  - `users/{id}.fcmToken` — ягона сатр. Илова `FcmService._saveToken`
 *    (`lib/services/fcm_service.dart`) ҳар ишга тушишда ва `onTokenRefresh`
 *    да merge билан ёзади — ўчирилган токен кейинги очилишда ўзи тикланади;
 *  - `drivers/{id}.fcmToken` — эски ёзув; маршрут/маҳаллий такси push'и ва
 *    `resolveFcmToken` заҳира сифатида ўқийди (иловада ҳозир ёзувчи йўқ);
 *  - `couriers/{id}.fcmToken` — rules рухсат беради, лекин D-CLEAN-1 дан бери
 *    ҳеч бир юбориш йўли ўқимайди — тегилмайди.
 *  Массив ёки `users/{id}/fcm_tokens` субколлекцияси `functions/` да
 *  ишлатилмайди (у фақат `functions_demand/notify/fcm.js` да, ўз тозалагичи бор).
 *
 * Қоидалар:
 *  1. «Ўлик» — ФАҚАТ `messaging/registration-token-not-registered` ва
 *     `messaging/invalid-registration-token`. `messaging/invalid-argument`
 *     КИРИТИЛМАГАН: firebase-admin 11.11.1 бу хатода токенни кўрсатувчи
 *     тузилмали майдон бермайди (фақат сервер матни), у эса payload хатосида
 *     ҳам келади — тирик токенни ўчириб юбориш хавфи. Қолган ҳамма хато
 *     (unavailable, internal, quota, third-party-auth, …) — вақтинча, ўчирилмайди.
 *  2. Ўчириш транзакцияда ва ФАҚАТ сақланган қиймат айнан ўша токен бўлса
 *     (CLAUDE.md 22-банд): орада қурилма янги токен ёзган бўлса — тегилмайди.
 *  3. Идемпотент: такрорий чақирув ҳеч нарса қилмайди (`not_found`).
 *  4. Best-effort: тозалаш хатоси хабар оқимини ҲЕЧ ҚАЧОН бузмайди (throw йўқ).
 *  5. Лог: тўлиқ токен ва телефон ЁЗИЛМАЙДИ — фақат охирги 6 / 4 белги.
 */

const TOKEN_FIELD = 'fcmToken';

/** Фақат шу иккита код токенни ўчиради (эга 2026-12-14). */
const DEAD_TOKEN_CODES = Object.freeze([
  'messaging/registration-token-not-registered',
  'messaging/invalid-registration-token',
]);
const DEAD = new Set(DEAD_TOKEN_CODES);

/** `sendEach` натижасида бир вақтда нечта транзакция (катта тарқатмада timeout бўлмасин). */
const BATCH_CONCURRENCY = 16;

/** Хато коди (`FirebaseMessagingError.code`), бўлмаса — бўш сатр. */
function fcmErrorCode(err) {
  if (!err) return '';
  const c = err.code || (err.errorInfo && err.errorInfo.code) || '';
  return typeof c === 'string' ? c : '';
}

/** `'dead'` — токен ўлик; `'transient'` — бошқа ҳар қандай хато; `'none'` — хато йўқ. */
function classifyFcmError(err) {
  if (!err) return 'none';
  return DEAD.has(fcmErrorCode(err)) ? 'dead' : 'transient';
}

function isDeadTokenError(err) {
  return classifyFcmError(err) === 'dead';
}

/** Охирги [n] белги — логда тўлиқ қиймат йўқ. */
function tail(v, n) {
  const s = String(v == null ? '' : v);
  return s.length <= n ? s : s.slice(-n);
}

/**
 * Тозалаш хатосининг фақат коди (gRPC рақами ёки сатр). Хабар матни ЁЗИЛМАЙДИ:
 * Firestore хатосида ҳужжат йўли (`users/998…` — телефон) бўлиши мумкин.
 */
function causeOf(e) {
  const c = e && e.code;
  return (typeof c === 'number' || typeof c === 'string') ? String(c).slice(0, 40) : 'unknown';
}

/** Такрорсиз, яроқли DocumentReference'лар (`path` бўйича). */
function uniqueRefs(refs) {
  const out = [];
  const seen = new Set();
  for (const r of Array.isArray(refs) ? refs : [refs]) {
    if (!r || typeof r.path !== 'string' || !r.id || seen.has(r.path)) continue;
    seen.add(r.path);
    out.push(r);
  }
  return out;
}

const RANK = { removed: 3, not_current: 2, not_found: 1 };

/**
 * @param {object} deps
 * @param {FirebaseFirestore.Firestore} deps.db
 * @param {typeof FirebaseFirestore.FieldValue} deps.FieldValue
 * @param {{log: Function, error: Function}} [deps.logger] тест учун
 */
function createFcmTokenCleanup(deps) {
  const { db, FieldValue } = deps;
  const logger = deps.logger || console;
  const log = (o) => { try { logger.log(JSON.stringify({ action: 'fcmTokenCleanup', ...o })); } catch (_) { /* лог ҳам оқимни бузмасин */ } };
  const logErr = (o) => { try { logger.error(JSON.stringify({ action: 'fcmTokenCleanup', ...o })); } catch (_) { /* */ } };

  /** Битта ҳужжат: сақланган қиймат айнан [token] бўлса — майдон ўчирилади. */
  function removeFromRef(ref, token) {
    return db.runTransaction(async (t) => {
      const snap = await t.get(ref);
      if (!snap.exists) return 'not_found';
      const cur = (snap.data() || {})[TOKEN_FIELD];
      if (typeof cur !== 'string' || cur === '') return 'not_found';
      if (cur !== token) return 'not_current';
      t.update(ref, { [TOKEN_FIELD]: FieldValue.delete() });
      return 'removed';
    });
  }

  /**
   * Ўлик деб аниқланган [token]ни [refs] (`fcmToken` майдони бор ҳужжатлар)
   * дан олиб ташлайди. Хатони текширмайди — чақирувчи ўзи таснифлаган.
   * @returns {Promise<'removed'|'not_current'|'not_found'|'cleanup_failed'>}
   */
  async function removeDeadToken({ token, refs, source = '', errorCode = '' }) {
    const list = uniqueRefs(refs);
    const base = { source, errorCode, tokenTail: tail(token, 6) };
    if (typeof token !== 'string' || token === '' || list.length === 0) {
      log({ ...base, result: 'not_found', userIdTail: list.length ? tail(list[0].id, 4) : '' });
      return 'not_found';
    }
    let best = '';
    for (const ref of list) {
      const one = { ...base, collection: ref.parent ? ref.parent.id : '', userIdTail: tail(ref.id, 4) };
      try {
        const r = await removeFromRef(ref, token);
        log({ ...one, result: r });
        if (!best || RANK[r] > RANK[best]) best = r;
      } catch (e) {
        logErr({ ...one, result: 'cleanup_failed', errorCode: 'FCM_TOKEN_CLEANUP_FAILED', cause: causeOf(e) });
      }
    }
    return best || 'cleanup_failed';
  }

  /**
   * Битта `send()` йиқилгандан кейин чақирилади. Ҳеч қачон throw қилмайди.
   * @param {Error} err `send()` хатоси
   * @param {{token: string, refs: Array, source?: string}} p — [refs]: токен ўқилган ҳужжат(лар)
   * @returns {Promise<'removed'|'not_current'|'not_found'|'skipped_transient'|'none'|'cleanup_failed'>}
   */
  async function afterSendError(err, { token, refs, source = '' } = {}) {
    try {
      const kind = classifyFcmError(err);
      if (kind === 'none') return 'none';
      const errorCode = fcmErrorCode(err) || 'unknown';
      if (kind !== 'dead') {
        const first = uniqueRefs(refs)[0];
        log({ source, result: 'skipped_transient', errorCode, userIdTail: first ? tail(first.id, 4) : '', tokenTail: tail(token, 6) });
        return 'skipped_transient';
      }
      return await removeDeadToken({ token, refs, source, errorCode });
    } catch (e) {
      logErr({ source, result: 'cleanup_failed', errorCode: 'FCM_TOKEN_CLEANUP_FAILED', cause: causeOf(e) });
      return 'cleanup_failed';
    }
  }

  /**
   * `sendEach(messages)` натижаси: `resp.responses[i]` ↔ `targets[i]`
   * (`{ token, refs }`, `messages` шу массивдан тартиби бузилмай қурилган бўлиши шарт).
   * Узунлик мос келмаса — ҲЕЧ НАРСА ўчирилмайди (нотўғри мослаш тирик токенни ўчирмасин).
   * Вақтинча хатолар бир қатор жамланма логга тушади. Ҳеч қачон throw қилмайди.
   */
  async function afterSendEach(resp, targets, { source = '' } = {}) {
    const sum = { failed: 0, dead: 0, removed: 0, notCurrent: 0, notFound: 0, skippedTransient: 0, cleanupFailed: 0 };
    try {
      const rs = resp && Array.isArray(resp.responses) ? resp.responses : [];
      if (rs.length === 0) return sum;
      const list = Array.isArray(targets) ? targets : [];
      if (rs.length !== list.length) {
        logErr({ source, result: 'skipped_mismatch', errorCode: 'FCM_CLEANUP_TARGETS_MISMATCH', responses: rs.length, targets: list.length });
        return sum;
      }
      const dead = [];
      const codes = {};
      rs.forEach((r, i) => {
        if (!r || r.success !== false) return;
        sum.failed += 1;
        if (isDeadTokenError(r.error)) { dead.push(i); return; }
        sum.skippedTransient += 1;
        const c = fcmErrorCode(r.error) || 'unknown';
        codes[c] = (codes[c] || 0) + 1;
      });
      sum.dead = dead.length;
      for (let k = 0; k < dead.length; k += BATCH_CONCURRENCY) {
        const part = await Promise.all(dead.slice(k, k + BATCH_CONCURRENCY).map((i) => removeDeadToken({
          token: list[i] && list[i].token, refs: list[i] && list[i].refs, source, errorCode: fcmErrorCode(rs[i].error),
        })));
        for (const r of part) {
          if (r === 'removed') sum.removed += 1;
          else if (r === 'not_current') sum.notCurrent += 1;
          else if (r === 'not_found') sum.notFound += 1;
          else sum.cleanupFailed += 1;
        }
      }
      if (sum.failed) {
        try {
          logger.log(JSON.stringify({ action: 'fcmTokenCleanupBatch', source, total: rs.length, ...sum, ...(Object.keys(codes).length ? { transientCodes: codes } : {}) }));
        } catch (_) { /* */ }
      }
    } catch (e) {
      logErr({ source, result: 'cleanup_failed', errorCode: 'FCM_TOKEN_CLEANUP_FAILED', cause: causeOf(e) });
    }
    return sum;
  }

  return { removeDeadToken, afterSendError, afterSendEach };
}

module.exports = {
  DEAD_TOKEN_CODES,
  TOKEN_FIELD,
  BATCH_CONCURRENCY,
  fcmErrorCode,
  classifyFcmError,
  isDeadTokenError,
  createFcmTokenCleanup,
};
