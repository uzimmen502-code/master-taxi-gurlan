/**
 * «Бошқа фойдаланувчига push» — сервер текширадиган callable (эга, 2026-12-06, 2-қадам).
 *
 * Муаммо: клиент `notifications/{id}` га ўзи ёзарди, `onNotificationCreate` (index.js) эса
 * юборувчини текширмай ҳақиқий FCM push юборарди. 1-қадам (firestore.rules
 * `notificationClientCreateOk`) тўғридан-тўғри ёзишни ягона илова оқимига торайтирди —
 * у эски APK'лар учун қолади.
 *
 * `sendUserNotification` — янги илова йўли. Клиент матн ҳам, қабул қилувчи ҳам ЮБОРМАЙДИ:
 * фақат `type` ва объект ID (масалан `bookingId`). Сервер:
 *   1. телефон токени (аноним сессия — PHONE_REQUIRED);
 *   2. `type` фақат [TYPES] рўйхатидан (TYPE_UNKNOWN);
 *   3. объект бўйича МУНОСАБАТ: юборувчи ким, қабул қилувчи ким — объектдан олинади
 *      (NOT_ALLOWED; объект йўқ бўлса ҳам шу код — борлиги ошкор бўлмайди);
 *   4. объект ҳолати (STATE_INVALID), қабул қилувчи рақами (TARGET_INVALID);
 *   5. идемпотентлик: хабар ID = `un_<type>_<refId>` — бир объектга бир тур хабари бир марта;
 *      такрор чақирув `duplicate: true` қайтаради, чегара ҳисобига қўшилмайди (21-банд);
 *   6. юборувчига соатлик чегара [LIMITS.perHour] (RATE_LIMITED);
 *   7. матн ҚАБУЛ ҚИЛУВЧИ тилида (`notif_i18n`, `users.appLang`);
 *   8. `notifications/{id}` ёзилади (`source: 'sendUserNotification'`) → мавжуд
 *      `onNotificationCreate` FCM юборади ва `sent: true` қилади; илова тингловчиси ўзгармайди.
 * Ҳаммаси битта транзакцияда (22-банд): икки параллел чақирувдан фақат биттаси ёзади.
 *
 * Турлар инвентари — клиентнинг `notifications` create йўллари (2026-12-06, lib/ + APK 117…138):
 *   intercity_pickup_request — шаҳарлараро ҳайдовчи бронни қабул қилди → йўловчига
 *     (intercity_bookings_repository.dart `acceptBooking`). Муносабат: caller ==
 *     `intercity_bookings/{bookingId}.driverId`, қабул қилувчи = `.userPhone`,
 *     ҳолат `confirmed`.
 *   Бошқа клиент create йўли ЙЎҚ: `NotificationDelivery.write()` ни ҳеч ким чақирмас эди;
 *   буюртма/курьер/чат/админ хабарларини сервер ўзи ёзади. Янги тур — шу жадвалга
 *   (муносабат + ҳолат + notif_i18n калити) ва test/user_notifications_cf.test.js га.
 *
 * Коллекциялар (client-write ЁПИҚ: firestore.rules'да match йўқ = рад):
 *   user_notification_usage/{uid} — соатлик чегара ҳисоби {hourKey, hourCount, updatedAt}.
 *
 * Хато: HttpsError message = uz_Cyrl матн, details = {code, messages: {uz_Cyrl, uz_Latn, ru}}
 * (family_links.js билан бир хил). Кодлар: PHONE_REQUIRED, TYPE_UNKNOWN, REF_INVALID,
 * NOT_ALLOWED, STATE_INVALID, TARGET_INVALID, RATE_LIMITED, NOTIFY_FAILED.
 * Лог: JSON, телефон фақат охирги 4 рақам (24-банд); матн логга ёзилмайди.
 *
 * Клиент тўғридан-тўғри create'ни ТЎЛИҚ ЁПИШ РЕЖАСИ (ҳозир ЁПИЛМАЙДИ, эга қарори кейин):
 *   1. Деплой тартиби: шу функция (номи билан) → callable ишлатадиган APK (N).
 *   2. Callable ёзган хабарда `source` бор; эски APK ёзганида йўқ (rules `hasOnly` уни
 *      тақиқлайди) — шу билан ажратилади.
 *   3. Эга `config/app_version.minSupportedBuild` ни N га қўяди (мавжуд дарвоза,
 *      lib/core/app_version_gate.dart) — дарвозали эски APK'лар янгиланишга мажбур.
 *      Дарвозадан олдинги APK'ларнинг шаҳарлараро оқими 2026-09-24 дан бери серверда
 *      (`intercityCreateBooking`) — улар бу йўлга етиб келмайди.
 *   4. Шундан кейин firestore.rules: `match /notifications` да `allow create: if false;` —
 *      ФАҚАТ rules деплойи (functions'сиз). Қайтариш — олдинги ruleset'ни қайта деплой.
 *   Алоҳида runtime флаг қўшилмади: rules деплойи ўзи калит, `config` эса клиентдан
 *   админ ёза оладиган жой — хавфсизлик калити учун мос эмас.
 */
'use strict';

const { render, langOfPhoneTx } = require('./notif_i18n');

const MODULE = 'user_notifications';
const NOTIFICATIONS = 'notifications';
const USAGE = 'user_notification_usage';
const SOURCE = 'sendUserNotification';

// PROPOSED (47-банд) — эга тасдиқлагунча. Ҳайдовчи бир рейсда ≤ 8 ўрин қабул қилади;
// 30/соат — оддий иш учун етарли, спамни тўхтатади. Ўзгартириш = шу константа.
const LIMITS = Object.freeze({
  perHour: 30,
});

// = firestore.rules `notificationClientCreateOk` даги bookingId шакли; Firestore авто-ID 20 белги.
const REF_ID_RE = /^[A-Za-z0-9_-]{1,64}$/;
// Каноник телефон ID (998 + 9 рақам ва ҳоказо) — deal_chats.js билан бир хил.
const UID_RE = /^\d{11,15}$/;

const TEXT = Object.freeze({
  PHONE_REQUIRED: ['Бу амал учун телефон рақамингиз билан киринг.', 'Bu amal uçun telefon raqamingiz bilan kiring.', 'Для этого действия войдите по номеру телефона.'],
  TYPE_UNKNOWN: ['Сўров нотўғри. Иловани янгиланг ва қайта уриниб кўринг.', 'Sörov notöğri. Ilovani yangilang va qayta urinib köring.', 'Неверный запрос. Обновите приложение и попробуйте снова.'],
  REF_INVALID: ['Сўров нотўғри. Иловани янгиланг ва қайта уриниб кўринг.', 'Sörov notöğri. Ilovani yangilang va qayta urinib köring.', 'Неверный запрос. Обновите приложение и попробуйте снова.'],
  NOT_ALLOWED: ['Бу фойдаланувчига хабар юбора олмайсиз.', 'Bu foydalanuvçiga xabar yubora olmaysiz.', 'Вы не можете отправить уведомление этому пользователю.'],
  STATE_INVALID: ['Ҳозирги ҳолатда хабар юбориб бўлмайди.', 'Hozirgi holatda xabar yuborib bölmaydi.', 'В текущем состоянии отправить уведомление нельзя.'],
  TARGET_INVALID: ['Қабул қилувчи топилмади.', 'Qabul qiluvçi topilmadi.', 'Получатель не найден.'],
  RATE_LIMITED: ['Жуда кўп хабар юборилди. Бироздан кейин қайта уриниб кўринг.', 'Juda köp xabar yuborildi. Birozdan keyin qayta urinib köring.', 'Слишком много уведомлений. Попробуйте немного позже.'],
  NOTIFY_FAILED: ['Хабарни юбориб бўлмади. Қайта уриниб кўринг.', 'Xabarni yuborib bölmadi. Qayta urinib köring.', 'Не удалось отправить уведомление. Попробуйте ещё раз.'],
});

const STATUS = Object.freeze({
  PHONE_REQUIRED: 'unauthenticated',
  TYPE_UNKNOWN: 'invalid-argument',
  REF_INVALID: 'invalid-argument',
  NOT_ALLOWED: 'permission-denied',
  STATE_INVALID: 'failed-precondition',
  TARGET_INVALID: 'failed-precondition',
  RATE_LIMITED: 'resource-exhausted',
  NOTIFY_FAILED: 'internal',
});

function messagesOf(code) {
  const t = TEXT[code] || TEXT.NOTIFY_FAILED;
  return { uz_Cyrl: t[0], uz_Latn: t[1], ru: t[2] };
}

/**
 * Рухсат этилган турлар. `authorize(ref, caller, h)` → `{target}` ёки `{code}`.
 * `ref` — объект ҳужжати маълумоти (йўқ бўлса `null`), `h` — {phoneMatch, canonicalUid}.
 */
const TYPES = Object.freeze({
  intercity_pickup_request: Object.freeze({
    i18nKey: 'intercity_pickup_request',
    refField: 'bookingId',
    collection: 'intercity_bookings',
    authorize(ref, caller, h) {
      if (!ref) return { code: 'NOT_ALLOWED' };
      if (!h.phoneMatch(caller, ref.driverId)) return { code: 'NOT_ALLOWED' };
      if (ref.status !== 'confirmed') return { code: 'STATE_INVALID' };
      const target = h.canonicalUid(ref.userPhone);
      if (!UID_RE.test(target) || target === caller) return { code: 'TARGET_INVALID' };
      return { target };
    },
    fields: (refId) => ({ bookingId: refId }),
  }),
});

/** Хабар ID — тур + объект (идемпотентлик калити). */
function notificationIdOf(type, refId) {
  return `un_${type}_${refId}`;
}

/** Соатлик чегара: `{allowed, next}` — соф функция (тест учун). */
function hourGate(usage, nowMs, perHour = LIMITS.perHour) {
  const key = Math.floor(nowMs / 3600000);
  const u = usage || {};
  const count = u.hourKey === key && Number.isInteger(u.hourCount) ? u.hourCount : 0;
  if (count >= perHour) return { allowed: false, next: null };
  return { allowed: true, next: { hourKey: key, hourCount: count + 1 } };
}

function attachUserNotifications(exportsObj, deps) {
  const { functions, db, admin, callerPhone, canonicalUid, phoneMatch } = deps;
  const HttpsError = functions.https.HttpsError;
  const ts = () => admin.firestore.FieldValue.serverTimestamp();
  const now = () => (deps.nowMs ? deps.nowMs() : Date.now());
  const fail = (code) => new HttpsError(STATUS[code] || 'internal', messagesOf(code).uz_Cyrl, { code, messages: messagesOf(code) });
  const log = (o) => console.log(JSON.stringify({ module: MODULE, ...o }));
  const tail = (p) => String(p || '').slice(-4);
  const helpers = { phoneMatch, canonicalUid };

  /** data: { type, bookingId } → { ok, duplicate, notificationId }. */
  exportsObj.sendUserNotification = functions.https.onCall(async (data, context) => {
    const started = Date.now();
    const base = { action: 'sendUserNotification' };
    const reject = (code, extra = {}) => {
      log({ ...base, ...extra, result: 'rejected', errorCode: code, durationMs: Date.now() - started });
      return fail(code);
    };

    const caller = context && context.auth ? canonicalUid(callerPhone(context)) : '';
    if (!UID_RE.test(caller)) throw reject('PHONE_REQUIRED');
    base.senderTail = tail(caller);

    const type = String((data && data.type) || '');
    const spec = Object.prototype.hasOwnProperty.call(TYPES, type) ? TYPES[type] : null;
    if (!spec) throw reject('TYPE_UNKNOWN', { type: type.slice(0, 40) });
    base.type = type;

    const refId = String((data && data[spec.refField]) || '').trim();
    if (!REF_ID_RE.test(refId)) throw reject('REF_INVALID');
    base.refId = refId;

    const notifRef = db.collection(NOTIFICATIONS).doc(notificationIdOf(type, refId));
    const usageRef = db.collection(USAGE).doc(caller);
    const objRef = db.collection(spec.collection).doc(refId);

    let out;
    try {
      out = await db.runTransaction(async (t) => {
        const [objSnap, notifSnap, usageSnap] = await Promise.all([t.get(objRef), t.get(notifRef), t.get(usageRef)]);
        // Аввал муносабат: бегона одам такрор чақириб хабар борлигини билиб ололмасин.
        const auth = spec.authorize(objSnap.exists ? objSnap.data() || {} : null, caller, helpers);
        if (auth.code) return { code: auth.code };
        if (notifSnap.exists) return { duplicate: true, target: auth.target };
        const gate = hourGate(usageSnap.exists ? usageSnap.data() : null, now());
        if (!gate.allowed) return { code: 'RATE_LIMITED' };
        const lang = await langOfPhoneTx(t, db, auth.target);
        const m = render(spec.i18nKey, lang);
        t.set(usageRef, { ...gate.next, updatedAt: ts() });
        t.create(notifRef, {
          targetPhone: auth.target,
          title: m.title,
          body: m.body,
          sent: false,
          type,
          ...spec.fields(refId),
          source: SOURCE,
          createdAt: ts(),
        });
        return { duplicate: false, target: auth.target, lang };
      });
    } catch (e) {
      log({ ...base, result: 'error', errorCode: 'NOTIFY_FAILED', message: String((e && e.message) || e).slice(0, 200), durationMs: Date.now() - started });
      throw fail('NOTIFY_FAILED');
    }
    if (out.code) throw reject(out.code);

    log({
      ...base,
      targetTail: tail(out.target),
      notificationId: notifRef.id,
      result: out.duplicate ? 'duplicate' : 'ok',
      ...(out.lang ? { lang: out.lang } : {}),
      durationMs: Date.now() - started,
    });
    return { ok: true, duplicate: out.duplicate, notificationId: notifRef.id };
  });
}

module.exports = {
  attachUserNotifications,
  TYPES, LIMITS, TEXT, STATUS, USAGE, SOURCE,
  messagesOf, hourGate, notificationIdOf,
};
