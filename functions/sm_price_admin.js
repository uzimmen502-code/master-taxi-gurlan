'use strict';
/**
 * «Нарх назорати» — «Нарх воситалари» 2-босқич, админ панели (эга 2026-12-14 — CONFIRMED): шубҳали нарх белгилари
 * (`sm_price_flags`, sm_price_index.js тунги иши ёзади) рўйхати, админ қарори ва индекс созламалари.
 *
 * Эга қарорлари (2026-12-14): «Нарх назорати» таби — шубҳали белгилар рўйхати; қарорлар «Нарх тўғри» (ok) ва «Таклифни
 * яшириш» (hide); индекс созламаларини (excludeGroupIds билан) таҳрирлаш. «Таклифни яшириш» — таклиф харидорларга
 * кўринмайди, ҳамкорга ички хабар «нарх текширувда». Амалга ошириш (лойиҳа раҳбари қарори): мавжуд модерация қайта
 * ишлатилади — таклиф модерацияга қайтади (smModeration 'pending' → effectiveSmStatus 'hidden'), админ таклифлар
 * модерацияси навбатида кўринади; нарх тузатилгач админ ўша ерда қайта тасдиқлайди (adminModerateSupermarketOffer —
 * smPriceHold'ни ўчиради).
 *
 * Callable'лар (фақат admin/superadmin — supermarket.requireAdmin; client'га ишонилмайди, 18-банд):
 *   adminListSmPriceFlags({ view: 'open'|'reviewed'|'closed', limit 1..100 = 50 })
 *     open — active && status 'open'; reviewed — active && status !== 'open'; closed — clearedDay ≥ бугун − 30 кун.
 *     → { ok, view, counts: {open, reviewed, closed}, flags: [flagView] }. Телефон/манзил ЙЎҚ (40-банд).
 *   adminReviewSmPriceFlag({ productId, decision: 'ok'|'hide' }) → { ok, changed, status, notified }
 *   adminGetSmPriceIndexSettings() → { ok, settings, problems, defaults, present }
 *   adminSetSmPriceIndexSettings({ settings: {…фақат маълум калитлар} }) → { ok, changed, settings }
 * Ҳар қарор ва созлама ўзгариши — транзакцияда, `admin_audit` ёзуви билан (41-банд); такрор чақирув — noop (21-банд).
 * Тунги иш билан чегара: тунги иш белгини транзакциясиз (batch) ёзади — sm_price_index.runPriceIndex изоҳи «Чегара
 * (очиқ, паст)»: ўқиш ва ёзиш орасида қарор ёзилса ва шу кеча (а)/(б) бўлса, қарор 'open' билан алмашади (тарихда қолади).
 * «Нарх тўғри» таклифга тегмайди: аввал «яшириш» бўлган таклиф модерация навбатида қолади (у ерда тасдиқланади).
 */

const sm = require('./supermarket');
const X = require('./sm_price_index');
const { normalizeLang } = require('./notif_i18n');

const MODULE = 'sm_price_admin';
const PRODUCTS = 'platform_products';
const ADMIN_AUDIT = 'admin_audit';
const VIEWS = Object.freeze(['open', 'reviewed', 'closed']);
const DECISIONS = Object.freeze(['ok', 'hide']);
/** Қарор → белги status'и (8-савол: 'open' дан бошқа ҳар қиймат — админ қарори). */
const DECISION_STATUS = Object.freeze({ ok: 'ok', hide: 'hidden' });
const LIMIT_DEFAULT = 50;
const LIMIT_MAX = 100;
/** «Ёпилган» кўриниши: охирги 30 кун (бугун − 30, Тошкент санаси). */
const CLOSED_DAYS = 30;
/** Созлама калитлари — ягона манба sm_price_index.DEFAULTS (қийматлар чегараси — sm_price_index.configOf). */
const SETTINGS_KEYS = Object.freeze(Object.keys(X.DEFAULTS));
/** Рўйхатда таклифдан фақат шу майдонлар ўқилади (ПИИ йўқ: smSeller'дан фақат хўжалик номи). */
const PRODUCT_INFO_FIELDS = Object.freeze(['name', 'smPartnerKey', 'smSeller.farmName', 'smStatus', 'smModeration', 'smPriceHold']);
const NAME_MAX = 120;

/**
 * Ҳамкорга хабар — «Таклифни яшириш» (эга 2026-12-14 «нарх текширувда»). Матн — PROPOSED (лойиҳа раҳбари таклифи; эга
 * тасдиқлайди). Уч тил (лойиҳа қоидаси); uz_Latn — лойиҳадаги сервер хабарлари ёзуви (ö, ş, ç — supermarket.js каби).
 */
const HOLD_TEXT = Object.freeze({
  uz_Cyrl: {
    title: 'Нарх текширувда',
    body: '“{name}” нархи бошқа сотувчиларникидан анча паст. Таклиф харидорларга вақтинча кўринмайди. Нархни текшириб, тузатинг — админ текширгач яна чиқади.',
  },
  uz_Latn: {
    title: 'Narx tekşiruvda',
    body: '“{name}” narxi boşqa sotuvçilarnikidan ança past. Taklif xaridorlarga vaqtinça körinmaydi. Narxni tekşirib, tuzating — admin tekşirgaç yana çiqadi.',
  },
  ru: {
    title: 'Цена на проверке',
    body: 'Цена “{name}” намного ниже, чем у других продавцов. Предложение временно скрыто от покупателей. Проверьте и исправьте цену — после проверки администратором оно снова появится.',
  },
});

/** Шу модул хато матнлари (админга; уч тил). Бошқа кодлар — supermarket.messagesOf. */
const MSG = Object.freeze({
  FLAG_NOT_ACTIVE: ['Бу белги ёпилган ёки топилмади. Рўйхатни янгиланг.', "Bu belgi yopilgan yoki topilmadi. Röyxatni yangilang.", 'Отметка закрыта или не найдена. Обновите список.'],
  NOT_PARTNER_OFFER: ['Бу ҳамкор таклифи эмас — уни бу ердан яшириб бўлмайди.', "Bu hamkor taklifi emas — uni bu yerdan yaşirib bölmaydi.", 'Это не предложение партнёра — его нельзя скрыть здесь.'],
  INVALID_SETTINGS: ['Созлама қиймати нотўғри. Текшириб, қайта уриниб кўринг.', "Sozlama qiymati notöğri. Tekşirib, qayta urinib köring.", 'Неверное значение настройки. Проверьте и попробуйте ещё раз.'],
});
function messagesOf(code) {
  const m = MSG[code];
  return m ? { uz_Cyrl: m[0], uz_Latn: m[1], ru: m[2] } : sm.messagesOf(code);
}

const isPlainObject = (v) => v !== null && typeof v === 'object' && !Array.isArray(v);
const str = (v) => (typeof v === 'string' ? v : '');
const strOrNull = (v) => (typeof v === 'string' && v ? v : null);
const intOrNull = (v) => (Number.isInteger(v) ? v : null);
const msOf = (v) => (v != null && typeof v.toMillis === 'function' ? v.toMillis() : null);
const cmpStr = (a, b) => (a < b ? -1 : a > b ? 1 : 0);

/**
 * Медианадан неча фоиз арзон (соф, бутун, пастга яхлитланган): floor((M2 − 2p) × 100 / M2). medianX2 ёки нарх бузуқ,
 * ёки нарх медианадан арзон эмас — 0.
 */
function pctBelow(medianX2, price) {
  if (!Number.isInteger(medianX2) || medianX2 <= 0 || !Number.isInteger(price) || price < 0) return 0;
  const d = medianX2 - 2 * price;
  return d > 0 ? Math.floor((d * 100) / medianX2) : 0;
}

/** Белги тарихи (соф): объект ёзувлар, Timestamp қийматлар → ms. */
function historyView(h) {
  return (Array.isArray(h) ? h : []).filter(isPlainObject).map((e) => {
    const out = {};
    for (const [k, v] of Object.entries(e)) out[k] = msOf(v) != null ? msOf(v) : v;
    return out;
  });
}

/** Таклиф маълумоти (соф): pd — таклиф майдонлари (PRODUCT_INFO_FIELDS) ёки null (таклиф йўқ). */
function productInfoOf(pd) {
  const p = isPlainObject(pd) ? pd : null;
  const seller = p && isPlainObject(p.smSeller) ? p.smSeller : null;
  return {
    name: p ? str(p.name).slice(0, NAME_MAX) : '',
    partnerOffer: !!p && str(p.smPartnerKey).trim() !== '',
    sellerName: seller ? str(seller.farmName).slice(0, NAME_MAX) : '',
    offerStatus: p ? str(p.smStatus) : '',
    moderation: p ? str(p.smModeration) : '',
    priceHold: !!p && p.smPriceHold === true,
    productExists: !!p,
  };
}

/** Белги кўриниши (соф): id — productId, d — белги ҳужжати, pd — productInfoOf кириши. */
function flagViewOf(id, d, pd) {
  const x = isPlainObject(d) ? d : {};
  const price = intOrNull(x.price);
  const medianX2 = intOrNull(x.medianX2);
  return {
    productId: id,
    groupId: str(x.groupId), varietyId: str(x.varietyId), regionId: str(x.regionId), unit: str(x.unit),
    price, offerPrice: intOrNull(x.offerPrice), medianX2, pct: pctBelow(medianX2, price),
    basis: str(x.basis), sellers: intOrNull(x.sellers), offers: intOrNull(x.offers), outlierPct: intOrNull(x.outlierPct),
    status: str(x.status), active: x.active === true,
    firstDay: strOrNull(x.firstDay), episodeDay: strOrNull(x.episodeDay), lastDay: strOrNull(x.lastDay),
    clearedDay: strOrNull(x.clearedDay), clearReason: strOrNull(x.clearReason),
    reviewedBy: strOrNull(x.reviewedBy), reviewedAtMs: msOf(x.reviewedAt),
    history: historyView(x.history),
    ...productInfoOf(pd),
  };
}

/**
 * Созлама қисмий ўзгариши (соф, ҚАТЪИЙ — configOf каби жимгина сукутга эмас): фақат маълум калитлар, ҳар қиймат
 * sm_price_index.configOf қоидасидан ўтиши шарт (чегаралар битта жойда). excludeGroupIds — такрорсиз, тартибланган.
 * Қайтаради { values } ёки { field } (биринчи нотўғри калит; объект эмас/бўш — 'settings').
 */
function parseSettingsPatch(input) {
  if (!isPlainObject(input)) return { field: 'settings' };
  const keys = Object.keys(input).sort(cmpStr);
  if (!keys.length) return { field: 'settings' };
  const values = {};
  for (const k of keys) {
    if (!SETTINGS_KEYS.includes(k)) return { field: k };
    let v = input[k];
    if (v === undefined) return { field: k };
    if (k === 'excludeGroupIds' && Array.isArray(v)) v = [...new Set(v)];
    if (X.configOf({ [k]: v }).problems.includes(k)) return { field: k };
    values[k] = k === 'excludeGroupIds' ? [...v].sort(cmpStr) : v;
  }
  return { values };
}

/** Сақланган ва янги қиймат тенгми (соф; массив — тартиби билан). */
function sameValue(a, b) {
  if (Array.isArray(a) || Array.isArray(b)) {
    return Array.isArray(a) && Array.isArray(b) && a.length === b.length && a.every((x, i) => x === b[i]);
  }
  return a === b;
}

/** configOf натижаси `problems`сиз. */
function settingsView(raw) {
  const { problems, ...settings } = X.configOf(raw);
  return { settings, problems };
}

function attachSmPriceAdmin(exportsObj, deps) {
  const { functions, db, admin, smApi, canonicalUid, notifyUserInApp } = deps;
  const HttpsError = functions.https.HttpsError;
  const FV = admin.firestore.FieldValue;
  const ts = () => FV.serverTimestamp();
  const now = () => (deps.nowMs ? deps.nowMs() : Date.now());
  const fail = (status, code, extra = {}) => new HttpsError(status, messagesOf(code).uz_Cyrl, { code, messages: messagesOf(code), ...extra });
  const log = (fields) => console.log(JSON.stringify({ module: MODULE, ...fields }));
  const flagCol = db.collection(X.FLAGS);
  const settingsRef = db.collection(X.CONFIG_DOC[0]).doc(X.CONFIG_DOC[1]);

  /**
   * Админ callable қобиғи: requireAdmin → handler → структуравий лог (module/action/result/userId/errorCode/durationMs;
   * ПИИ йўқ). Кутилмаган хато — фойдаланувчига INTERNAL (stack trace эмас, 25-банд).
   */
  const adminCallable = (action, handler) => functions.https.onCall(async (data, context) => {
    const t0 = Date.now();
    let actor = '';
    try {
      actor = await smApi.requireAdmin(context);
      const { out, logFields = {} } = await handler(isPlainObject(data) ? data : {}, actor);
      log({ action, result: out.changed === false ? 'noop' : 'ok', userId: actor, ...logFields, durationMs: Date.now() - t0 });
      return out;
    } catch (e) {
      const code = (e && e.details && e.details.code) || 'INTERNAL';
      log({ action, result: 'error', errorCode: code, ...(actor ? { userId: actor } : {}), durationMs: Date.now() - t0 });
      if (e instanceof HttpsError) throw e;
      console.error(JSON.stringify({ module: MODULE, action, errorCode: 'INTERNAL', message: String((e && e.message) || e).slice(0, 300) }));
      throw fail('internal', 'INTERNAL');
    }
  });

  // ── 1. Рўйхат ──
  exportsObj.adminListSmPriceFlags = adminCallable('adminListSmPriceFlags', async (data) => {
    const view = data.view == null ? 'open' : data.view;
    if (!VIEWS.includes(view)) throw fail('invalid-argument', 'INVALID_REQUEST', { field: 'view' });
    const limit = data.limit == null ? LIMIT_DEFAULT : data.limit;
    if (!Number.isInteger(limit) || limit < 1 || limit > LIMIT_MAX) throw fail('invalid-argument', 'INVALID_REQUEST', { field: 'limit' });
    const cutoff = X.addDays(X.dayKeyOf(now()), -CLOSED_DAYS);
    // Битта майдонли сўровлар (композит индекс керак эмас): фаоллар — хотирада ажратилади; ёпилганлар — clearedDay
    // бўйича (қайта белгиланганда planFlagWrite clearedDay'ни ўчиради — фаолда бўлмайди).
    const closedQ = flagCol.where('clearedDay', '>=', cutoff);
    const [activeSnap, closedCount, closedSnap] = await Promise.all([
      flagCol.where('active', '==', true).get(),
      closedQ.count().get(),
      view === 'closed' ? closedQ.orderBy('clearedDay', 'desc').limit(limit).get() : null,
    ]);
    const active = activeSnap.docs.map((s) => ({ id: s.id, d: s.data() || {} }));
    const isOpen = (x) => x.d.status === 'open';
    const counts = { open: active.filter(isOpen).length, reviewed: active.filter((x) => !isOpen(x)).length, closed: closedCount.data().count };
    let picked;
    if (view === 'closed') {
      picked = closedSnap.docs.map((s) => ({ id: s.id, d: s.data() || {} })).filter((x) => x.d.active !== true)
        .sort((a, b) => cmpStr(str(b.d.clearedDay), str(a.d.clearedDay)) || cmpStr(a.id, b.id));
    } else {
      const pctOf = (x) => pctBelow(x.d.medianX2, x.d.price);
      picked = active.filter((x) => (view === 'open' ? isOpen(x) : !isOpen(x)))
        .sort((a, b) => pctOf(b) - pctOf(a) || cmpStr(a.id, b.id)).slice(0, limit);
    }
    const refs = picked.map((x) => db.collection(PRODUCTS).doc(x.id));
    const pSnaps = refs.length ? await db.getAll(...refs, { fieldMask: [...PRODUCT_INFO_FIELDS] }) : [];
    const flags = picked.map((x, i) => flagViewOf(x.id, x.d, pSnaps[i] && pSnaps[i].exists ? (pSnaps[i].data() || {}) : null));
    return { out: { ok: true, view, counts, flags }, logFields: { view, limit, returned: flags.length, ...counts } };
  });

  /** Ҳамкорга «нарх текширувда» (best-effort; хато — лог, қарор бекор бўлмайди). → true агар хабар ёзилди. */
  async function notifyPriceHold(productId, name) {
    try {
      const pp = await db.collection(PRODUCTS).doc(productId).collection('private').doc('partner').get();
      const sellerId = pp.exists ? String((pp.data() || {}).sellerId || '') : '';
      const u = sellerId ? await smApi.userDocRef(canonicalUid(sellerId)) : null;
      if (!u) {
        log({ action: 'adminReviewSmPriceFlag', result: 'notify_skipped', errorCode: sellerId ? 'SM_PRICE_HOLD_SELLER_NOT_USER' : 'SM_PRICE_HOLD_NO_SELLER', productId });
        return false;
      }
      const m = HOLD_TEXT[normalizeLang(u.data.appLang)] || HOLD_TEXT.uz_Cyrl;
      await notifyUserInApp({
        userId: u.ref.id, title: m.title, body: m.body.split('{name}').join(name), category: 'order',
        source: 'sm_price_hold', dataType: 'sm_price_hold', extraData: { productId },
      });
      return true;
    } catch (e) {
      log({ action: 'adminReviewSmPriceFlag', result: 'notify_error', errorCode: 'SM_PRICE_HOLD_NOTIFY_FAILED', productId, message: String((e && e.message) || e).slice(0, 200) });
      return false;
    }
  }

  // ── 2. Қарор ──
  exportsObj.adminReviewSmPriceFlag = adminCallable('adminReviewSmPriceFlag', async (data, actor) => {
    const productId = typeof data.productId === 'string' ? data.productId : '';
    const decision = typeof data.decision === 'string' ? data.decision : '';
    if (!sm.PRODUCT_ID_RE.test(productId)) throw fail('invalid-argument', 'INVALID_REQUEST', { field: 'productId' });
    if (!DECISIONS.includes(decision)) throw fail('invalid-argument', 'INVALID_REQUEST', { field: 'decision' });
    const status = DECISION_STATUS[decision];
    const flagRef = flagCol.doc(productId);
    const prodRef = db.collection(PRODUCTS).doc(productId);
    const res = await db.runTransaction(async (t) => {
      const [fSnap, pSnap] = await Promise.all([t.get(flagRef), decision === 'hide' ? t.get(prodRef) : null]);
      const prev = fSnap.exists ? (fSnap.data() || {}) : null;
      if (!prev || prev.active !== true) throw fail('failed-precondition', 'FLAG_NOT_ACTIVE', { productId });
      let name = '';
      if (decision === 'hide') {
        const p = pSnap && pSnap.exists ? (pSnap.data() || {}) : null;
        if (!p || !str(p.smPartnerKey).trim()) throw fail('failed-precondition', 'NOT_PARTNER_OFFER', { productId });
        if (prev.status === status && p.smPriceHold === true && p.smModeration === 'pending') return { changed: false, prevStatus: prev.status };
        name = String(p.name || productId).slice(0, 80);
        // Мавжуд модерация (эга 2026-12-14): pending → харидорга hidden (effectiveSmStatus), админ навбатида кўринади.
        t.update(prodRef, {
          smModeration: 'pending', smStatus: 'hidden', smPriceHold: true, smPriceHoldAt: ts(),
          smModeratedAt: ts(), smModeratedBy: actor, updatedAt: ts(),
        });
      } else if (prev.status === status) {
        return { changed: false, prevStatus: prev.status };
      }
      const entry = { day: X.dayKeyOf(now()), event: 'reviewed', decision, by: actor };
      if (Number.isInteger(prev.offerPrice)) entry.price = prev.offerPrice;
      t.update(flagRef, { status, reviewedBy: actor, reviewedAt: ts(), updatedAt: ts(), history: X.appendHistory(prev.history, entry) });
      t.set(db.collection(ADMIN_AUDIT).doc(), {
        kind: 'sm_price_flag_review', actor, target: `${X.FLAGS}/${productId}`, decision, prevStatus: str(prev.status), at: ts(),
      });
      return { changed: true, prevStatus: prev.status, name };
    });
    const notified = res.changed && decision === 'hide' ? await notifyPriceHold(productId, res.name) : false;
    return {
      out: { ok: true, changed: res.changed, status, notified },
      logFields: { productId, decision, changed: res.changed, prevStatus: str(res.prevStatus), notified },
    };
  });

  // ── 3. Созлама ──
  exportsObj.adminGetSmPriceIndexSettings = adminCallable('adminGetSmPriceIndexSettings', async () => {
    const snap = await settingsRef.get();
    const { settings, problems } = settingsView(snap.exists ? snap.data() : null);
    return { out: { ok: true, settings, problems, defaults: X.DEFAULTS, present: snap.exists }, logFields: { present: snap.exists, problems: problems.length } };
  });

  exportsObj.adminSetSmPriceIndexSettings = adminCallable('adminSetSmPriceIndexSettings', async (data, actor) => {
    const parsed = parseSettingsPatch(data.settings);
    if (parsed.field) throw fail('invalid-argument', 'INVALID_SETTINGS', { field: parsed.field });
    const values = parsed.values;
    if (values.excludeGroupIds && values.excludeGroupIds.length) {
      // Гуруҳ id тахмин қилинмайди (1-банд): фақат таксономиядаги гуруҳлар (sm_price_index.groupUnitsOf — ўша тузилма).
      const tax = await db.collection(sm.TAXONOMY_DOC[0]).doc(sm.TAXONOMY_DOC[1]).get();
      const known = X.groupUnitsOf(tax.exists ? tax.data() : null);
      const unknown = values.excludeGroupIds.filter((id) => !Object.prototype.hasOwnProperty.call(known, id));
      if (unknown.length) throw fail('invalid-argument', 'INVALID_SETTINGS', { field: 'excludeGroupIds', unknown });
    }
    const res = await db.runTransaction(async (t) => {
      const snap = await t.get(settingsRef);
      const raw = snap.exists ? (snap.data() || {}) : {};
      const changedKeys = Object.keys(values).filter((k) => !sameValue(raw[k], values[k]));
      if (!changedKeys.length) return { changed: false, raw, changedKeys };
      const before = {};
      const after = {};
      for (const k of changedKeys) {
        before[k] = raw[k] === undefined ? null : raw[k];
        after[k] = values[k];
      }
      t.set(settingsRef, { ...after, updatedAt: ts(), updatedBy: actor }, { merge: true });
      t.set(db.collection(ADMIN_AUDIT).doc(), {
        kind: 'sm_price_index_settings', actor, target: `${X.CONFIG_DOC[0]}/${X.CONFIG_DOC[1]}`, before, after, at: ts(),
      });
      return { changed: true, raw: { ...raw, ...after }, changedKeys };
    });
    return { out: { ok: true, changed: res.changed, settings: settingsView(res.raw).settings }, logFields: { changed: res.changed, keys: res.changedKeys } };
  });
}

module.exports = {
  MODULE, VIEWS, DECISIONS, DECISION_STATUS, LIMIT_DEFAULT, LIMIT_MAX, CLOSED_DAYS, SETTINGS_KEYS, PRODUCT_INFO_FIELDS, HOLD_TEXT, MSG,
  messagesOf, pctBelow, historyView, productInfoOf, flagViewOf, parseSettingsPatch, sameValue, settingsView, attachSmPriceAdmin,
};
