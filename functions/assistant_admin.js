'use strict';
/**
 * AVA AI созламалари — админ (С7, эга 2026-12-15).
 *
 * `settings/assistant` ҳужжати клиентга ёпиқ (rules: на ўқиш, на ёзиш — админ ҳам; assistant_settings_rules.test.js).
 * Бу ЯГОНА ёзиш йўли: фақат ОҚ РЎЙХАТ майдонлари, тур/чегара текшируви, ўзгарган калитлар бўйича admin_audit
 * (ким, қачон, олдин → кейин; 41-банд), версия қулфи (ихтиёрий `expectedVersion`), идемпотент (бир хил қиймат —
 * ёзув ва audit йўқ).
 *
 * ҲЕЧ ҚАЧОН қайтарилмайди ва қабул қилинмайди: `systemPrompt`, `extraKnowledge` (бутун промпт), `freeProPhones`
 * (телефонлар + текин Plus — пул, 40-банд), `packages` (нархлар), `priceSearchTesterIds`.
 *
 * Callables (us-central1): assistantAdminGetSettings, assistantAdminUpdateSettings. Рол: admin | superadmin
 * (мавжуд `requireCallerRoles`, бошқа админ созламалари билан бир хил).
 */

const { ASSISTANT_DEFAULTS } = require('./assistant_chat');
const contract = require('./ava_ai/contract');

const SETTINGS_DOC = Object.freeze(['settings', 'assistant']);
const ADMIN_AUDIT = 'admin_audit';
const ADMIN_ROLES = Object.freeze(['admin', 'superadmin']);
const REASONING_EFFORTS = Object.freeze(['none', 'minimal', 'low', 'medium', 'high', 'xhigh']);
const PRICE_SEARCH_STAGES = Object.freeze(['off', 'internal', 'public']);
const MODEL_RE = /^[A-Za-z0-9][A-Za-z0-9._:-]{0,63}$/;
const PHONE_RE = /^998\d{9}$/;
const DISTRICT_RE = /^[a-z0-9_]{1,64}$/;
const LIST_MAX = 200;
/** Кунлик бюджет (USD) — ПУЛ ЭМАС (OpenAI харажат чегараси); 0.01 аниқлик, 0..1000 (PROPOSED юқори чегара). */
const BUDGET_MAX_USD = 1000;
/** Агент сукутлари (шартнома §5: stage `off`, бюджет INTERNAL $3). */
const AGENT_DEFAULTS = Object.freeze({ agentStage: 'off', agentTesterIds: [], agentPilotDistrictIds: [], dailyBudgetUsd: 3 });

/** Оқ рўйхат (тартиб — audit/жавобда барқарор). */
const EDITABLE_KEYS = Object.freeze([
  'enabled', 'model', 'utilityModel', 'reasoningEffort', 'utilityReasoningEffort',
  'agentStage', 'agentTesterIds', 'agentPilotDistrictIds', 'dailyBudgetUsd',
  'priceSearchStage', 'freeDailyLimit', 'proDailyLimit',
]);
/** Маълум, лекин бу йўлдан ўзгартирилмайдиган (рад — жимгина ташланмайди). */
const FORBIDDEN_KEYS = Object.freeze(['systemPrompt', 'extraKnowledge', 'freeProPhones', 'packages', 'priceSearchTesterIds']);

const MSG = Object.freeze({
  UNAUTHENTICATED: ['Илтимос, тизимга киринг.', 'Iltimos, tizimga kiring.', 'Пожалуйста, войдите в систему.'],
  PERMISSION_DENIED: ['Бу амал учун рухсат йўқ.', 'Bu amal uçun ruxsat yöq.', 'Нет доступа к этому действию.'],
  SETTINGS_INVALID: ['Созлама нотўғри. Майдонларни текширинг.', "Sozlama notöğri. Maydonlarni tekşiring.", 'Неверные настройки. Проверьте поля.'],
  VERSION_CONFLICT: ['Созламани бошқа админ ўзгартирди. Янгилаб, қайта уриниб кўринг.', "Sozlamani boşqa admin özgartirdi. Yangilab, qayta urinib köring.", 'Настройки изменил другой админ. Обновите и попробуйте снова.'],
  INTERNAL: ['Амални бажариб бўлмади. Қайта уриниб кўринг.', "Amalni bajarib bölmadi. Qayta urinib köring.", 'Не удалось выполнить. Попробуйте ещё раз.'],
});
const messagesOf = (code) => { const m = MSG[code] || MSG.INTERNAL; return { uz_Cyrl: m[0], uz_Latn: m[1], ru: m[2] }; };

const isPlainObject = (v) => v != null && typeof v === 'object' && !Array.isArray(v);
const digits = (v) => String(v == null ? '' : v).replace(/\D/g, '');
function canonPhone(v) {
  const d = digits(v);
  return d.length === 9 ? `998${d}` : d;
}

/** Барқарор сатр (калитлар тартибланган) — тенгликни солиштириш учун. */
function stable(v) {
  if (Array.isArray(v)) return `[${v.map(stable).join(',')}]`;
  if (isPlainObject(v)) return `{${Object.keys(v).sort().map((k) => `${JSON.stringify(k)}:${stable(v[k])}`).join(',')}}`;
  return JSON.stringify(v === undefined ? null : v);
}

const intIn = (v, a, b) => Number.isInteger(v) && v >= a && v <= b;

/**
 * Кириш патчини текшириш (соф). Фақат берилган калитлар; ҳар бири тур/чегара бўйича.
 * → { ok:true, patch } | { ok:false, errors:[code key] }.
 */
function validatePatch(raw) {
  const errors = [];
  const err = (code, k) => { if (errors.length < 30) errors.push(`${code} ${k}`); };
  if (!isPlainObject(raw)) return { ok: false, errors: ['SETTINGS_NOT_OBJECT'] };
  const keys = Object.keys(raw);
  if (!keys.length) return { ok: false, errors: ['SETTINGS_EMPTY'] };
  const patch = {};
  for (const k of keys) {
    const v = raw[k];
    if (FORBIDDEN_KEYS.includes(k)) { err('FIELD_FORBIDDEN', k); continue; }
    if (!EDITABLE_KEYS.includes(k)) { err('FIELD_UNKNOWN', k.slice(0, 40)); continue; }
    switch (k) {
      case 'enabled':
        if (typeof v !== 'boolean') err('TYPE_BOOL', k); else patch[k] = v;
        break;
      case 'model':
      case 'utilityModel':
        if (typeof v !== 'string' || !MODEL_RE.test(v.trim())) err('MODEL_INVALID', k); else patch[k] = v.trim();
        break;
      case 'reasoningEffort':
      case 'utilityReasoningEffort':
        if (!REASONING_EFFORTS.includes(v)) err('EFFORT_INVALID', k); else patch[k] = v;
        break;
      case 'agentStage':
        if (!contract.AGENT_STAGES.includes(v)) err('STAGE_INVALID', k); else patch[k] = v;
        break;
      case 'priceSearchStage':
        if (!PRICE_SEARCH_STAGES.includes(v)) err('STAGE_INVALID', k); else patch[k] = v;
        break;
      case 'agentTesterIds': {
        if (!Array.isArray(v) || v.length > LIST_MAX) { err('LIST_INVALID', k); break; }
        const out = [];
        let bad = false;
        for (const x of v) {
          const c = canonPhone(x);
          if (typeof x !== 'string' || !PHONE_RE.test(c)) { bad = true; break; }
          if (!out.includes(c)) out.push(c);
        }
        if (bad) err('PHONE_INVALID', k); else patch[k] = out;
        break;
      }
      case 'agentPilotDistrictIds': {
        if (!Array.isArray(v) || v.length > LIST_MAX) { err('LIST_INVALID', k); break; }
        const out = [];
        let bad = false;
        for (const x of v) {
          const id = typeof x === 'string' ? x.trim() : '';
          if (!DISTRICT_RE.test(id)) { bad = true; break; }
          if (!out.includes(id)) out.push(id);
        }
        if (bad) err('DISTRICT_INVALID', k); else patch[k] = out;
        break;
      }
      case 'dailyBudgetUsd': {
        // 0.01 аниқлик: центларда бутун (float сақланади — шартнома майдони USD; ҳисоб srv-core'да микро-USD бутун).
        const cents = typeof v === 'number' && Number.isFinite(v) ? Math.round(v * 100) : NaN;
        if (!Number.isInteger(cents) || Math.abs(v * 100 - cents) > 1e-6 || cents < 0 || cents > BUDGET_MAX_USD * 100) err('BUDGET_INVALID', k);
        else patch[k] = cents / 100;
        break;
      }
      case 'freeDailyLimit':
        if (!intIn(v, 0, 1000)) err('LIMIT_INVALID', k); else patch[k] = v;
        break;
      case 'proDailyLimit':
        if (!intIn(v, 0, 10000)) err('LIMIT_INVALID', k); else patch[k] = v;
        break;
      default:
        err('FIELD_UNKNOWN', k);
    }
  }
  return errors.length ? { ok: false, errors } : { ok: true, patch };
}

/** Ҳужжат → админга кўриниш: ФАҚАТ оқ рўйхат (сукутлар билан), махфий майдонлар йўқ. */
function settingsView(doc) {
  const d = isPlainObject(doc) ? doc : {};
  const D = { ...ASSISTANT_DEFAULTS, ...AGENT_DEFAULTS };
  const out = {};
  for (const k of EDITABLE_KEYS) {
    if (d[k] !== undefined && d[k] !== null) out[k] = Array.isArray(d[k]) ? [...d[k]] : d[k];
    else out[k] = Array.isArray(D[k]) ? [...D[k]] : (D[k] === undefined ? null : D[k]);
  }
  return out;
}

/** Ўзгарган калитлар (соф): {before, after} фақат фарқлилар учун; before — ҳужжатдаги қиймат (йўқ → null). */
function diffPatch(cur, patch) {
  const before = {};
  const after = {};
  for (const k of EDITABLE_KEYS) {
    if (!Object.prototype.hasOwnProperty.call(patch, k)) continue;
    const prev = cur && cur[k] !== undefined ? cur[k] : null;
    if (stable(prev) === stable(patch[k])) continue;
    before[k] = prev;
    after[k] = patch[k];
  }
  return { before, after, keys: Object.keys(after) };
}

function attachAssistantAdmin(exportsObj, deps) {
  const { functions, db, admin, requireCallerRoles } = deps;
  const HttpsError = functions.https.HttpsError;
  const FV = admin.firestore.FieldValue;
  const ts = () => FV.serverTimestamp();
  // Илова админ экрани details.reason (қисқа машина коди)ни кўрсатади; code — бошқа админ callable'лар билан бир хил.
  const fail = (status, code, extra = {}) => new HttpsError(status, messagesOf(code).uz_Cyrl, { code, reason: code, messages: messagesOf(code), ...extra });
  const log = (fields) => console.log(JSON.stringify({ module: 'assistant_admin', ...fields }));
  const tail = (p) => String(p || '').slice(-4);
  const ref = () => db.collection(SETTINGS_DOC[0]).doc(SETTINGS_DOC[1]);

  async function requireAdmin(context) {
    try {
      return await requireCallerRoles(context, ADMIN_ROLES, 'Admin role required');
    } catch (e) {
      if (e instanceof HttpsError) throw fail(e.code, e.code === 'unauthenticated' ? 'UNAUTHENTICATED' : 'PERMISSION_DENIED');
      throw e;
    }
  }

  exportsObj.assistantAdminGetSettings = functions.https.onCall(async (data, context) => {
    const actor = await requireAdmin(context);
    const snap = await ref().get();
    const d = snap.exists ? (snap.data() || {}) : {};
    log({ action: 'assistantAdminGetSettings', result: 'ok', userId: tail(actor) });
    return {
      ok: true,
      settings: settingsView(d),
      version: Number.isInteger(d.version) ? d.version : 0,
      editable: [...EDITABLE_KEYS],
      options: {
        reasoningEfforts: [...REASONING_EFFORTS],
        agentStages: [...contract.AGENT_STAGES],
        priceSearchStages: [...PRICE_SEARCH_STAGES],
        budgetMaxUsd: BUDGET_MAX_USD,
      },
    };
  });

  exportsObj.assistantAdminUpdateSettings = functions.https.onCall(async (data, context) => {
    const started = Date.now();
    const actor = await requireAdmin(context);
    const v = validatePatch(data && data.settings);
    if (!v.ok) throw fail('invalid-argument', 'SETTINGS_INVALID', { errors: v.errors });
    const expected = data && Number.isInteger(data.expectedVersion) ? data.expectedVersion : null;
    const reason = typeof (data && data.reason) === 'string' ? data.reason.trim().slice(0, 300) : '';
    let out;
    try {
      out = await db.runTransaction(async (t) => {
        const snap = await t.get(ref());
        const cur = snap.exists ? (snap.data() || {}) : null;
        const curVersion = cur && Number.isInteger(cur.version) ? cur.version : 0;
        const diff = diffPatch(cur, v.patch);
        // Идемпотент: ўзгариш йўқ — ёзув ҳам, audit ҳам йўқ (такрор юбориш версия зиддияти бермайди).
        if (!diff.keys.length) return { changed: false, version: curVersion, changedKeys: [], settings: settingsView(cur) };
        if (expected != null && expected !== curVersion) throw fail('failed-precondition', 'VERSION_CONFLICT', { version: curVersion });
        const version = curVersion + 1;
        // merge: бошқа майдонлар (systemPrompt, freeProPhones, packages …) тегилмайди.
        t.set(ref(), { ...diff.after, version, updatedAt: ts(), updatedBy: actor }, { merge: true });
        t.set(db.collection(ADMIN_AUDIT).doc(), {
          kind: 'assistant_settings', actor, target: `${SETTINGS_DOC.join('/')} v${version}`,
          keys: diff.keys, before: diff.before, after: diff.after, reason, at: ts(),
        });
        // Жавоб — сақлангандан кейинги САМАРАЛИ қийматлар (сукутлар билан; илова админ экрани шуни кўрсатади).
        return { changed: true, version, changedKeys: diff.keys, settings: settingsView({ ...(cur || {}), ...diff.after }) };
      });
    } catch (e) {
      if (e instanceof HttpsError) {
        log({ action: 'assistantAdminUpdateSettings', result: 'error', errorCode: (e.details && e.details.code) || e.code, userId: tail(actor) });
        throw e;
      }
      console.error(JSON.stringify({ module: 'assistant_admin', action: 'assistantAdminUpdateSettings', result: 'error', errorCode: 'INTERNAL', error: String((e && e.message) || e).slice(0, 200) }));
      throw fail('internal', 'INTERNAL');
    }
    // Логда қийматлар йўқ (тестчи телефонлари — 24/40-банд): фақат калитлар ва версия.
    log({ action: 'assistantAdminUpdateSettings', result: 'ok', userId: tail(actor), changed: out.changed, version: out.version, changedKeys: out.changedKeys, duration: Date.now() - started });
    return { ok: true, ...out };
  });
}

module.exports = {
  attachAssistantAdmin,
  // соф (тестлар)
  validatePatch, settingsView, diffPatch, stable, messagesOf,
  EDITABLE_KEYS, FORBIDDEN_KEYS, REASONING_EFFORTS, PRICE_SEARCH_STAGES, AGENT_DEFAULTS, SETTINGS_DOC, BUDGET_MAX_USD,
};
