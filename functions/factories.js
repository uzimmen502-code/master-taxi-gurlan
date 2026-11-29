/**
 * «ИШЛАБ ЧИҚАРУВЧИ ЗАВОД/ФАБРИКАЛАР» (эга қарори 2026-11-28).
 *
 * Завод = мавжуд бизнес харитаси объекти `businesses/{id}` (category `manufacturing` — 30 турдан бири,
 * `business_directory.js` CATEGORIES). Янги коллекция ЙЎҚ (3/4-банд); бу модул фақат иккита сервер майдонини
 * ёзади (rules: `businesses` client-write ЁПИҚ):
 *
 *   factory: {                 — эганинг ЎЗ танлови (тизим таклиф қилади, завод ўзи ёқади)
 *     sellWholesale            Улгуржида сотиш (мавжуд `wholesale_sellers/{эга}` sellerType manufacturer — илова улайди)
 *     showVideos               саҳифада эганинг AVAGram видеолари
 *     publishVacancies         саҳифада ва «Вакансиялар»да шу заводнинг вакансиялари
 *     avaSupplierReady         «AVA'га таъминотчи бўлишга тайёрман» — фақат белги, админ кўради (буюртма мантиғи ЙЎҚ)
 *     avaSupplierReadyAt       белги ёқилган пайт (ўчирилса ўчирилади)
 *     updatedAt
 *   }
 *   producerVerification: {    — «Тасдиқланган ишлаб чиқарувчи» нишони
 *     status                   pending | approved | rejected
 *     requestedAt, decidedAt?, decidedBy? ('auto' | админ телефони), note?
 *   }
 *
 * Тасдиқлаш режими: `settings/app.producerVerifyAutoApprove` (true — AUTO: сўров дарҳол `approved`; йўқ/false —
 * MANUAL: `pending`, админ рўйхатидан қарор) — бошқа авто-тасдиқ калитлари каби. Ҳар қарор ва режим алмашуви
 * `admin_audit`га (41-банд): kind `producer_verification` / `producer_auto_approve_set`.
 *
 * Диагностика кодлари: BUSINESS_NOT_FOUND, BUSINESS_NOT_OWNER, BUSINESS_BLOCKED, FACTORY_NOT_MANUFACTURING,
 * FACTORY_OPTIONS_INVALID, VERIFY_DECISION_INVALID, REASON_REQUIRED.
 */
'use strict';

/*
 * 2026-11-29 (эга: «хабарларни тўла-тўкис тузат», «нишонни тузат»):
 *   • Хабарлар (3 тил, `users/{id}.appLang`): MANUAL сўров → админларга; тасдиқ / рад (сабаб) / бекор қилиш (сабаб)
 *     → эгага; тасдиқланган заводнинг номи/тавсифи ўзгарса → қайта текширув (MANUAL: pending + админларга хабар;
 *     AUTO: тасдиқ сақланади, audit `content_changed_auto`). Хабар хатоси асосий амални бузмайди (лог).
 *   • Админ «Бекор қилиш» (decision `revoked`): фақат `approved`дан, сабаб шарт; ҳолат `rejected` + `revokedAt`
 *     (мижоз аввалги 3 ҳолатни билади — эски иловалар бузилмайди), audit to `revoked`.
 *   • Сабаб `producerVerification.note` да (эга «Бошқариш» экранида кўради).
 */

const moderationModes = require('./moderation_modes');
const { normalizeLang, langOfPhone } = require('./notif_i18n');

/** Хабар матнлари (uz_Cyrl / uz_Latn (янги алифбо) / ru). `{name}`, `{reason}` — ўринбосарлар. */
const MESSAGES = Object.freeze({
  producer_request_admin: {
    uz_Cyrl: { title: '🏭 Ишлаб чиқарувчини тасдиқлаш сўрови', body: '«{name}» «Тасдиқланган ишлаб чиқарувчи» нишонини сўради.' },
    uz_Latn: { title: '🏭 Işlab çiqaruvçini tasdiqlaş sörovi', body: '«{name}» «Tasdiqlangan işlab çiqaruvçi» nişonini söradi.' },
    ru: { title: '🏭 Запрос на подтверждение производителя', body: '«{name}» запросил знак «Проверенный производитель».' },
  },
  producer_rereview_admin: {
    uz_Cyrl: { title: '🏭 Ишлаб чиқарувчи қайта текширувга', body: '«{name}» номи ёки тавсифини ўзгартирди — нишон қайта текширилсин.' },
    uz_Latn: { title: '🏭 Işlab çiqaruvçi qayta tekşiruvga', body: '«{name}» nomi yoki tavsifini özgartirdi — nişon qayta tekşirilsin.' },
    ru: { title: '🏭 Производитель на повторной проверке', body: '«{name}» изменил название или описание — знак нужно проверить заново.' },
  },
  producer_approved: {
    uz_Cyrl: { title: '✅ Тасдиқланган ишлаб чиқарувчи', body: '«{name}» саҳифасида энди «Тасдиқланган ишлаб чиқарувчи» нишони кўринади.' },
    uz_Latn: { title: '✅ Tasdiqlangan işlab çiqaruvçi', body: '«{name}» sahifasida endi «Tasdiqlangan işlab çiqaruvçi» nişoni körinadi.' },
    ru: { title: '✅ Проверенный производитель', body: 'На странице «{name}» теперь показан знак «Проверенный производитель».' },
  },
  producer_rejected: {
    uz_Cyrl: { title: '❌ Тасдиқ сўрови рад этилди', body: '«{name}»: {reason}. Камчиликни тузатиб, қайта сўраш мумкин.' },
    uz_Latn: { title: '❌ Tasdiq sörovi rad etildi', body: '«{name}»: {reason}. Kamçilikni tuzatib, qayta söraş mumkin.' },
    ru: { title: '❌ Запрос на подтверждение отклонён', body: '«{name}»: {reason}. Исправьте и отправьте запрос снова.' },
  },
  producer_revoked: {
    uz_Cyrl: { title: '⚠️ «Тасдиқланган ишлаб чиқарувчи» нишони олиб ташланди', body: '«{name}»: {reason}. Камчиликни тузатиб, қайта сўраш мумкин.' },
    uz_Latn: { title: '⚠️ «Tasdiqlangan işlab çiqaruvçi» nişoni olib taşlandi', body: '«{name}»: {reason}. Kamçilikni tuzatib, qayta söraş mumkin.' },
    ru: { title: '⚠️ Знак «Проверенный производитель» снят', body: '«{name}»: {reason}. Исправьте и отправьте запрос снова.' },
  },
  producer_rereview_owner: {
    uz_Cyrl: { title: '🏭 Нишон қайта текширувда', body: '«{name}» номи ёки тавсифи ўзгаргани учун «Тасдиқланган ишлаб чиқарувчи» нишони қайта текширилмоқда.' },
    uz_Latn: { title: '🏭 Nişon qayta tekşiruvda', body: '«{name}» nomi yoki tavsifi özgargani uçun «Tasdiqlangan işlab çiqaruvçi» nişoni qayta tekşirilmoqda.' },
    ru: { title: '🏭 Знак на повторной проверке', body: 'Название или описание «{name}» изменилось, знак «Проверенный производитель» проверяется заново.' },
  },
});

/** Соф: калит + тил + ўринбосарлар → { title, body }. Номаълум тил — uz_Cyrl. */
function renderFactoryMessage(key, lang, params = {}) {
  const m = MESSAGES[key];
  if (!m) throw new Error(`FACTORY_MESSAGE_UNKNOWN:${key}`);
  const t = m[normalizeLang(lang)] || m.uz_Cyrl;
  const fill = (s) => s.replace(/\{(\w+)\}/g, (_, k) => String(params[k] == null ? '' : params[k]));
  return { title: fill(t.title), body: fill(t.body) };
}

/** Қайта текширув керакми (соф): тасдиқланган завод номи ёки тавсифи ўзгарди. */
function needsReReview(cur, fields) {
  const c = cur || {};
  if (c.category !== 'manufacturing') return false;
  const pv = c.producerVerification && typeof c.producerVerification === 'object' ? c.producerVerification : {};
  if (pv.status !== 'approved') return false;
  const f = fields || {};
  const norm = (v) => String(v == null ? '' : v).trim();
  return norm(c.name) !== norm(f.name) || norm(c.description) !== norm(f.description);
}

const COLLECTION = 'businesses';
const ADMIN_AUDIT = 'admin_audit';
const AUTO_KEY = moderationModes.MODERATION_MODES.producerVerify.field; // 'producerVerifyAutoApprove'
const ADMIN_ROLES = Object.freeze(['admin', 'superadmin']);
const FACTORY_CATEGORY = 'manufacturing';
const OPTION_KEYS = Object.freeze(['sellWholesale', 'showVideos', 'publishVacancies', 'avaSupplierReady']);
const VERIFY_STATUSES = Object.freeze(['pending', 'approved', 'rejected']);
const DOC_ID_RE = /^[A-Za-z0-9_-]{1,128}$/;

/** Келган танлов → 4 та bool (соф функция). Бирортаси bool бўлмаса — `null`. */
function normalizeOptions(raw) {
  const d = raw && typeof raw === 'object' ? raw : {};
  const out = {};
  for (const k of OPTION_KEYS) {
    if (typeof d[k] !== 'boolean') return null;
    out[k] = d[k];
  }
  return out;
}

/** Ҳозирги `factory` харитасидаги танлов (йўқ — ҳаммаси false). */
function currentOptions(cur) {
  const f = cur && cur.factory && typeof cur.factory === 'object' ? cur.factory : {};
  const out = {};
  for (const k of OPTION_KEYS) out[k] = f[k] === true;
  return out;
}

/**
 * Тасдиқ сўровининг кейинги ҳолати (соф функция): [cur] — ҳозирги `producerVerification.status` ('' йўқ).
 * Аллақачон pending/approved — ўзгармайди (`null`); йўқ ёки rejected — auto бўлса approved, акс ҳолда pending.
 */
function nextVerifyStatus(cur, auto) {
  if (cur === 'pending' || cur === 'approved') return null;
  return auto ? 'approved' : 'pending';
}

const NOTIFY_ADMIN_LIMIT = 20;

/**
 * Хабар юборувчилар (index.js ва business_directory.js учун умумий). `notifyUserInApp` йўқ (тест/эски deps) —
 * жимгина ўтказилади. Ҳар хато логга, амал бузилмайди.
 */
function makeFactoryNotifier({ db, notifyUserInApp }) {
  const log = (o) => console.log(JSON.stringify({ module: 'factories', ...o }));
  async function notifyOne(phone, key, params, businessId) {
    if (typeof notifyUserInApp !== 'function' || !phone) return false;
    try {
      const lang = await langOfPhone(db, phone);
      const { title, body } = renderFactoryMessage(key, lang, params);
      await notifyUserInApp({
        userId: phone, title, body, category: 'info', source: 'factory_verification',
        dataType: 'factory_verification', screen: 'news', extraData: { businessId: String(businessId || '') },
      });
      return true;
    } catch (e) {
      log({ action: 'notify', key, businessId, result: 'error', errorCode: 'NOTIFY_FAILED', error: String((e && e.message) || e).slice(0, 160) });
      return false;
    }
  }
  async function notifyAdmins(key, params, businessId) {
    if (typeof notifyUserInApp !== 'function') return 0;
    try {
      const snap = await db.collection('users').where('role', 'in', ADMIN_ROLES).limit(NOTIFY_ADMIN_LIMIT).get();
      let n = 0;
      for (const d of snap.docs) {
        if (await notifyOne(d.id, key, params, businessId)) n += 1;
      }
      return n;
    } catch (e) {
      log({ action: 'notifyAdmins', key, businessId, result: 'error', errorCode: 'NOTIFY_FAILED', error: String((e && e.message) || e).slice(0, 160) });
      return 0;
    }
  }
  return { notifyOne, notifyAdmins };
}

/**
 * Эга объектни таҳрирлаганда (business_directory upsertMyBusiness, транзакция ичида): тасдиқланган завод номи/тавсифи
 * ўзгарса — қайта текширув. [settingsData] — `settings/app` (шу транзакцияда ўқилган). Қайтади:
 * `null` (керак эмас) ёки { patch, audit, event } — `event` 'rereview_pending' | 'rereview_auto'.
 */
function reReviewPlan(cur, fields, settingsData, FieldValue) {
  if (!needsReReview(cur, fields)) return null;
  const auto = moderationModes.isModeAuto(settingsData || {}, 'producerVerify');
  const pv = cur.producerVerification || {};
  if (auto) {
    return {
      patch: null,
      audit: { kind: 'producer_verification', actor: 'auto', from: 'approved', to: 'approved', reason: 'content_changed_auto' },
      event: 'rereview_auto',
    };
  }
  return {
    patch: {
      producerVerification: {
        status: 'pending',
        requestedAt: FieldValue.serverTimestamp(),
        reason: 'content_changed',
        ...(pv.decidedAt ? { prevDecidedAt: pv.decidedAt } : {}),
      },
    },
    audit: { kind: 'producer_verification', actor: 'system', from: 'approved', to: 'pending', reason: 'content_changed' },
    event: 'rereview_pending',
  };
}

function attachFactories(exportsObj, deps) {
  const {
    functions, db, admin, callerPhone, canonicalUid, requireCallerRoles,
  } = deps;
  const HttpsError = functions.https.HttpsError;
  const ts = () => admin.firestore.FieldValue.serverTimestamp();
  const fail = (status, code) => new HttpsError(status, code, { code });
  const log = (o) => console.log(JSON.stringify({ module: 'factories', ...o }));
  const notifier = makeFactoryNotifier({ db, notifyUserInApp: deps.notifyUserInApp });

  function requireUser(context) {
    if (!context || !context.auth) throw new HttpsError('unauthenticated', 'Authentication required');
    const uid = canonicalUid(callerPhone(context));
    if (!uid || uid.length < 12) throw new HttpsError('unauthenticated', 'Phone token required');
    return uid;
  }

  function businessRef(v) {
    const id = String(v == null ? '' : v).trim();
    if (!DOC_ID_RE.test(id)) throw fail('invalid-argument', 'BUSINESS_NOT_FOUND');
    return db.collection(COLLECTION).doc(id);
  }

  // Yagona o'quvchi (moderation_modes.js, rejim `producerVerify` = `settings/app.producerVerifyAutoApprove`).
  async function autoMode() {
    return moderationModes.readModeAuto(db, 'producerVerify');
  }

  /**
   * Эга: data { businessId, sellWholesale, showVideos, publishVacancies, avaSupplierReady, requestVerification? }
   * → { ok, changed, verification }. Идемпотент: ўша танлов қайта — ёзув йўқ (21-банд).
   */
  exportsObj.setMyFactoryOptions = functions.https.onCall(async (data, context) => {
    const started = Date.now();
    const uid = requireUser(context);
    const d = data || {};
    const ref = businessRef(d.businessId);
    const options = normalizeOptions(d);
    if (!options) throw fail('invalid-argument', 'FACTORY_OPTIONS_INVALID');
    const wantVerify = d.requestVerification === true;
    const auto = wantVerify ? await autoMode() : false;
    let out;
    try {
      out = await db.runTransaction(async (t) => {
        const snap = await t.get(ref);
        const cur = snap.exists ? (snap.data() || {}) : null;
        if (!cur) throw fail('not-found', 'BUSINESS_NOT_FOUND');
        if (cur.ownerId !== uid) throw fail('permission-denied', 'BUSINESS_NOT_OWNER');
        if (cur.status === 'blocked') throw fail('failed-precondition', 'BUSINESS_BLOCKED');
        if (cur.category !== FACTORY_CATEGORY) throw fail('failed-precondition', 'FACTORY_NOT_MANUFACTURING');
        const before = currentOptions(cur);
        const optsChanged = OPTION_KEYS.some((k) => before[k] !== options[k]);
        const curStatus = cur.producerVerification && VERIFY_STATUSES.includes(cur.producerVerification.status)
          ? cur.producerVerification.status : '';
        const nextStatus = wantVerify ? nextVerifyStatus(curStatus, auto) : null;
        if (!optsChanged && !nextStatus) return { changed: false, verification: curStatus };
        const patch = {};
        if (optsChanged) {
          patch.factory = {
            ...options,
            ...(options.avaSupplierReady
              ? { avaSupplierReadyAt: before.avaSupplierReady && cur.factory.avaSupplierReadyAt
                ? cur.factory.avaSupplierReadyAt : ts() }
              : {}),
            updatedAt: ts(),
          };
        }
        if (nextStatus) {
          patch.producerVerification = {
            status: nextStatus,
            requestedAt: ts(),
            ...(nextStatus === 'approved' ? { decidedAt: ts(), decidedBy: 'auto' } : {}),
          };
          if (nextStatus === 'approved') {
            t.set(db.collection(ADMIN_AUDIT).doc(), {
              kind: 'producer_verification', actor: 'auto', target: ref.id, from: curStatus || 'none',
              to: 'approved', reason: 'auto_approve', at: ts(),
            });
          }
        }
        t.update(ref, patch);
        return { changed: true, verification: nextStatus || curStatus, newStatus: nextStatus, name: String(cur.name || '') };
      });
    } catch (e) {
      log({ action: 'setMyFactoryOptions', userId: uid, businessId: ref.id, result: 'error',
        errorCode: (e && e.details && e.details.code) || 'INTERNAL', durationMs: Date.now() - started });
      throw e;
    }
    log({ action: 'setMyFactoryOptions', userId: uid, businessId: ref.id, result: out.changed ? 'updated' : 'noop',
      verification: out.verification || 'none', durationMs: Date.now() - started });
    // Хабарлар — транзакциядан КЕЙИН (retry икки марта юбормасин; 21-банд): янги ҳолат бўлгандагина.
    if (out.newStatus === 'pending') await notifier.notifyAdmins('producer_request_admin', { name: out.name }, ref.id);
    if (out.newStatus === 'approved') await notifier.notifyOne(uid, 'producer_approved', { name: out.name }, ref.id);
    return { ok: true, changed: out.changed, verification: out.verification };
  });

  /**
   * Админ: data { businessId, decision: 'approved' | 'rejected', reason? (rejected — шарт, ≥ 3) }
   * → { ok, changed }. `admin_audit` (producer_verification). Ўша қарор қайта — ёзув йўқ.
   */
  exportsObj.adminSetProducerVerification = functions.https.onCall(async (data, context) => {
    const started = Date.now();
    const actor = await requireCallerRoles(context, ADMIN_ROLES, 'Admin role required');
    const d = data || {};
    const decision = String(d.decision || '');
    if (!['approved', 'rejected', 'revoked'].includes(decision)) throw fail('invalid-argument', 'VERIFY_DECISION_INVALID');
    const reason = String(d.reason == null ? '' : d.reason).trim().slice(0, 300);
    if (decision !== 'approved' && reason.length < 3) throw fail('invalid-argument', 'REASON_REQUIRED');
    const ref = businessRef(d.businessId);
    const out = await db.runTransaction(async (t) => {
      const snap = await t.get(ref);
      const cur = snap.exists ? (snap.data() || {}) : null;
      if (!cur) throw fail('not-found', 'BUSINESS_NOT_FOUND');
      if (cur.category !== FACTORY_CATEGORY) throw fail('failed-precondition', 'FACTORY_NOT_MANUFACTURING');
      const pv = cur.producerVerification && typeof cur.producerVerification === 'object' ? cur.producerVerification : {};
      const from = VERIFY_STATUSES.includes(pv.status) ? pv.status : 'none';
      // «Бекор қилиш» — фақат тасдиқланган нишонни; ҳолат rejected + revokedAt (эски мижоз 3 ҳолатни билади).
      if (decision === 'revoked' && from !== 'approved') {
        if (from === 'rejected' && pv.revokedAt) return { changed: false };
        throw fail('failed-precondition', 'VERIFY_NOT_APPROVED');
      }
      const status = decision === 'revoked' ? 'rejected' : decision;
      if (from === status) return { changed: false };
      t.update(ref, {
        producerVerification: {
          status,
          ...(pv.requestedAt ? { requestedAt: pv.requestedAt } : { requestedAt: ts() }),
          decidedAt: ts(),
          decidedBy: actor,
          ...(reason ? { note: reason } : {}),
          ...(decision === 'revoked' ? { revokedAt: ts() } : {}),
        },
      });
      t.set(db.collection(ADMIN_AUDIT).doc(), {
        kind: 'producer_verification', actor, target: ref.id, from, to: decision, reason, at: ts(),
      });
      return { changed: true, ownerId: String(cur.ownerId || ''), name: String(cur.name || '') };
    });
    log({ action: 'adminSetProducerVerification', userId: actor, businessId: ref.id, decision,
      result: out.changed ? 'updated' : 'noop', durationMs: Date.now() - started });
    if (out.changed && /^\d{12}$/.test(out.ownerId)) {
      const key = decision === 'approved' ? 'producer_approved' : decision === 'revoked' ? 'producer_revoked' : 'producer_rejected';
      await notifier.notifyOne(out.ownerId, key, { name: out.name, reason }, ref.id);
    }
    return { ok: true, changed: out.changed };
  });

  /** Админ: data { enabled } → { ok, enabled, changed }. `settings/app.producerVerifyAutoApprove` + audit. */
  exportsObj.adminSetProducerAutoApprove = functions.https.onCall(async (data, context) => {
    const actor = await requireCallerRoles(context, ADMIN_ROLES, 'Admin role required');
    const enabled = !!(data && data.enabled === true);
    // Yagona yozuvchi: settings/app maydoni + admin_audit (kind `moderation_mode_set`, mode `producerVerify`).
    const res = await moderationModes.setModerationModeTx(db, admin, {
      mode: 'producerVerify', enabled, actor, source: 'adminSetProducerAutoApprove',
    });
    const out = { changed: res.changed };
    log({ action: 'adminSetProducerAutoApprove', userId: actor, enabled, result: out.changed ? 'updated' : 'noop' });
    return { ok: true, enabled, ...out };
  });
}

module.exports = {
  attachFactories, normalizeOptions, currentOptions, nextVerifyStatus,
  needsReReview, reReviewPlan, renderFactoryMessage, makeFactoryNotifier, MESSAGES,
  OPTION_KEYS, VERIFY_STATUSES, AUTO_KEY, FACTORY_CATEGORY,
};
