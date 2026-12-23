'use strict';
/**
 * Робот тушунмаган сўзлар (эга 2026-12-23, robot158 SPEC «Сервер контракти» — номлар ЎЗГАРМАСИН).
 *
 * Callables (us-central1, minInstances йўқ):
 *  - robotReportUnknown({text})            — меҳмон ҳам чақиради; PII бўлиши мумкин бўлган матн жимгина ташланади;
 *  - adminListRobotUnknownWords({limit})   — admin | superadmin; count бўйича камаювчи, dismissed'сиз;
 *  - adminDismissRobotUnknownWord({id})    — admin | superadmin; dismissed:true + admin_audit (41-банд).
 *
 * `robot_unknown_words/{sha1(norm)}` = { word, count, firstAt, lastAt, dismissed?, dismissedAt? }.
 * Фойдаланувчи ID'си, телефони, IP СақЛАНМАЙДИ ва логга ЧИҚМАЙДИ (40-банд). Клиент коллекцияни тўғридан-тўғри
 * ўқимайди/ёзмайди — rules'да match йўқ (сукут бўйича рад).
 *
 * Composite index ИШЛАТИЛМАЙДИ (эга 2026-12-23): рўйхат `orderBy('count','desc')` (автоматик битта майдон индекси),
 * dismissed код ичида сузилади; саҳифа = limit×2, кўпи билан LIST_MAX_PAGES саҳифа.
 */

const crypto = require('crypto');

const COL = 'robot_unknown_words';
const ADMIN_AUDIT = 'admin_audit';
const ADMIN_ROLES = Object.freeze(['admin', 'superadmin']);
const WORD_MAX = 60;
/** Нормаллаштиришдан олдин хом матн шу узунликка қирқилади (катта payload'да арзон regex). */
const RAW_MAX = 300;
const DIGITS_DROP = 7;
/** Бир сўз учун ҳисоблагич ёзуви кўпи билан секундига 1 (арзон суиистеъмол тўсиғи). */
const WRITE_MIN_GAP_MS = 1000;
const LIST_DEFAULT = 100;
const LIST_MAX = 200;
const LIST_MAX_PAGES = 3;
const ID_RE = /^[0-9a-f]{40}$/;

const MSG = Object.freeze({
  UNAUTHENTICATED: ['Илтимос, тизимга киринг.', 'Iltimos, tizimga kiring.', 'Пожалуйста, войдите в систему.'],
  PERMISSION_DENIED: ['Бу амал учун рухсат йўқ.', "Bu amal uchun ruxsat yo'q.", 'Нет доступа к этому действию.'],
  ID_INVALID: ['Сўз топилмади.', "So'z topilmadi.", 'Слово не найдено.'],
  NOT_FOUND: ['Сўз топилмади.', "So'z topilmadi.", 'Слово не найдено.'],
  INTERNAL: ['Амални бажариб бўлмади. Қайта уриниб кўринг.', "Amalni bajarib bo'lmadi. Qayta urinib ko'ring.", 'Не удалось выполнить. Попробуйте ещё раз.'],
});
const messagesOf = (code) => { const m = MSG[code] || MSG.INTERNAL; return { uz_Cyrl: m[0], uz_Latn: m[1], ru: m[2] }; };

/** Нормаллаштириш (соф): trim, кичик ҳарф, бўшлиқлар битта, ≤ WORD_MAX белги. Сатр бўлмаса — ''. */
function normalizeWord(raw) {
  if (typeof raw !== 'string') return '';
  return raw.slice(0, RAW_MAX).toLowerCase().replace(/\s+/gu, ' ').trim().slice(0, WORD_MAX).trim();
}

/**
 * PII бўлиши мумкинми (соф): ≥ 7 рақам (телефон, карта, ҳужжат), `@` (email/username), `http` ёки `www` (ҳавола).
 * Қирқишдан ОЛДИНГИ матнда текширилади — 60 белги чегарасида бўлинган рақам ҳам ушланади.
 */
function looksLikePii(raw) {
  const s = typeof raw === 'string' ? raw.slice(0, RAW_MAX).toLowerCase() : '';
  const digitCount = (s.match(/\p{Nd}/gu) || []).length;
  return digitCount >= DIGITS_DROP || s.includes('@') || s.includes('http') || s.includes('www');
}

/** Кириш → { drop: reason } | { word, id } (соф). */
function prepareReport(raw) {
  if (looksLikePii(raw)) return { drop: 'pii' };
  const word = normalizeWord(raw);
  if (!word) return { drop: 'empty' };
  return { word, id: crypto.createHash('sha1').update(word, 'utf8').digest('hex') };
}

/** limit 1..200, сукут 100 (соф). */
function clampLimit(v) {
  const n = Number(v);
  if (!Number.isFinite(n)) return LIST_DEFAULT;
  return Math.min(LIST_MAX, Math.max(1, Math.floor(n)));
}

const toMs = (v) => (v && typeof v.toMillis === 'function' ? v.toMillis() : null);

function attachRobotWords(exportsObj, deps) {
  const { functions, db, admin, requireCallerRoles } = deps;
  const HttpsError = functions.https.HttpsError;
  const FV = admin.firestore.FieldValue;
  const ts = () => FV.serverTimestamp();
  const fail = (status, code) => new HttpsError(status, messagesOf(code).uz_Cyrl, { code, reason: code, messages: messagesOf(code) });
  // Логда матн, сўз, uid, телефон, IP ЙЎҚ (24/40-банд).
  const log = (fields) => console.log(JSON.stringify({ module: 'robot_words', ...fields }));
  const tail = (p) => String(p || '').slice(-4);

  async function requireAdmin(context) {
    try {
      return await requireCallerRoles(context, ADMIN_ROLES, 'Admin role required');
    } catch (e) {
      if (e instanceof HttpsError) throw fail(e.code, e.code === 'unauthenticated' ? 'UNAUTHENTICATED' : 'PERMISSION_DENIED');
      throw e;
    }
  }

  // Меҳмон ҳам чақиради: context.auth ўқилмайди ва сақланмайди.
  exportsObj.robotReportUnknown = functions.https.onCall(async (data) => {
    const started = Date.now();
    const p = prepareReport(data && data.text);
    if (p.drop) {
      log({ action: 'robotReportUnknown', result: 'dropped', reason: p.drop });
      return { ok: true, dropped: true };
    }
    let result;
    try {
      const ref = db.collection(COL).doc(p.id);
      result = await db.runTransaction(async (t) => {
        const snap = await t.get(ref);
        if (!snap.exists) {
          t.create(ref, { word: p.word, count: 1, firstAt: ts(), lastAt: ts() });
          return 'created';
        }
        const last = toMs((snap.data() || {}).lastAt);
        if (last != null && Date.now() - last < WRITE_MIN_GAP_MS) return 'throttled';
        // dismissed тегилмайди: админ рад этган сўз ҳисобланаверади, лекин рўйхатга қайтмайди.
        t.update(ref, { word: p.word, count: FV.increment(1), lastAt: ts() });
        return 'incremented';
      });
    } catch (e) {
      console.error(JSON.stringify({ module: 'robot_words', action: 'robotReportUnknown', result: 'error', errorCode: 'INTERNAL', error: String((e && e.message) || e).slice(0, 200) }));
      throw fail('internal', 'INTERNAL');
    }
    log({ action: 'robotReportUnknown', result, duration: Date.now() - started });
    return result === 'throttled' ? { ok: true, throttled: true } : { ok: true };
  });

  exportsObj.adminListRobotUnknownWords = functions.https.onCall(async (data, context) => {
    const started = Date.now();
    const actor = await requireAdmin(context);
    const limit = clampLimit(data && data.limit);
    const pageSize = limit * 2;
    const items = [];
    let cursor = null;
    let pages = 0;
    let scanned = 0;
    while (items.length < limit && pages < LIST_MAX_PAGES) {
      let q = db.collection(COL).orderBy('count', 'desc').limit(pageSize);
      if (cursor) q = q.startAfter(cursor);
      const snap = await q.get();
      pages += 1;
      scanned += snap.size;
      for (const d of snap.docs) {
        const v = d.data() || {};
        if (v.dismissed === true) continue;
        items.push({ id: d.id, word: String(v.word || ''), count: Number.isInteger(v.count) ? v.count : 0, lastAt: toMs(v.lastAt) });
        if (items.length >= limit) break;
      }
      if (snap.size < pageSize) break;
      cursor = snap.docs[snap.docs.length - 1];
    }
    log({ action: 'adminListRobotUnknownWords', result: 'ok', userId: tail(actor), limit, returned: items.length, scanned, pages, duration: Date.now() - started });
    return { ok: true, items };
  });

  exportsObj.adminDismissRobotUnknownWord = functions.https.onCall(async (data, context) => {
    const started = Date.now();
    const actor = await requireAdmin(context);
    const id = typeof (data && data.id) === 'string' ? data.id.trim() : '';
    if (!ID_RE.test(id)) throw fail('invalid-argument', 'ID_INVALID');
    const ref = db.collection(COL).doc(id);
    let result;
    try {
      result = await db.runTransaction(async (t) => {
        const snap = await t.get(ref);
        if (!snap.exists) throw fail('not-found', 'NOT_FOUND');
        const v = snap.data() || {};
        // Идемпотент: аллақачон рад этилган — ёзув ҳам, audit ҳам йўқ.
        if (v.dismissed === true) return 'already';
        t.update(ref, { dismissed: true, dismissedAt: ts() });
        t.create(db.collection(ADMIN_AUDIT).doc(), {
          kind: 'robot_unknown_word_dismiss', actor, target: `${COL}/${id}`, word: String(v.word || ''),
          before: { dismissed: false }, after: { dismissed: true }, at: ts(),
        });
        return 'dismissed';
      });
    } catch (e) {
      if (e instanceof HttpsError) {
        log({ action: 'adminDismissRobotUnknownWord', result: 'error', errorCode: (e.details && e.details.code) || e.code, userId: tail(actor) });
        throw e;
      }
      console.error(JSON.stringify({ module: 'robot_words', action: 'adminDismissRobotUnknownWord', result: 'error', errorCode: 'INTERNAL', error: String((e && e.message) || e).slice(0, 200) }));
      throw fail('internal', 'INTERNAL');
    }
    log({ action: 'adminDismissRobotUnknownWord', result, userId: tail(actor), duration: Date.now() - started });
    return result === 'already' ? { ok: true, alreadyDismissed: true } : { ok: true };
  });
}

module.exports = {
  attachRobotWords,
  // соф (тестлар)
  normalizeWord, looksLikePii, prepareReport, clampLimit,
  COL, WORD_MAX, DIGITS_DROP, WRITE_MIN_GAP_MS, LIST_MAX,
};
