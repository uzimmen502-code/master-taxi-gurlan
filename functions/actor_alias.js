/**
 * Махфийлик 2-қисм, S2 (эга 2026-12-15, «ҳа»): оммавий/рўйхатланадиган ҳужжатлардаги админ «актор» майдонлари
 * (`moderatedBy`, `approvedBy`, `blockedBy`, `updatedBy`, `lastEditedBy`, `hiddenBy`) телефон эмас — ТАХАЛЛУС.
 * Шартнома: docs/privacy2_contract.md §5.
 *
 * Тахаллус: `users/{телефон}.actorAlias` = `adm_` + 12 тасодифий hex — бир марта, ТРАНЗАКЦИЯДА (realty.js
 * `ensureOwnerKey` намунаси: икки параллел чақирув икки хил калит ёзмасин). Фақат сервер ёзади (rules: клиент
 * create/update қила олмайди). Ҳақиқий рақам — `admin_audit`да (фақат админ) қолади; тахаллусдан рақамни топиш —
 * `users where actorAlias == …` (админ/сервер).
 * Телефон бўлмаган актор (`auto`, `system…`, `script:…`) — ўзгаришсиз.
 */
'use strict';

const crypto = require('crypto');
const { phone12 } = require('./owner_uid');

const ALIAS_RE = /^adm_[0-9a-f]{12}$/;
const PHONE_ACTOR_RE = /^\+?\d{9,15}$/;
/** Актор майдонлари (backfill воситаси ва тестлар учун ягона рўйхат). */
const ACTOR_FIELDS = Object.freeze(['moderatedBy', 'approvedBy', 'blockedBy', 'updatedBy', 'lastEditedBy', 'hiddenBy']);
/** admin_pin.js PANEL_ROLES билан бир хил — админ панелига кира оладиганлар. */
const PANEL_ROLES = Object.freeze(['admin', 'superadmin', 'dispatcher', 'finance', 'auditor']);

/** Актор қиймати телефонми (тоза). */
function isPhoneActor(v) {
  return typeof v === 'string' && PHONE_ACTOR_RE.test(v.trim().replace(/[\s()-]/g, ''));
}

const newAlias = () => `adm_${crypto.randomBytes(6).toString('hex')}`;

function createActorAlias({ db }) {
  const cache = new Map();

  /**
   * Актор → оммага ёзиладиган қиймат. Телефон эмас — ўзи; телефон — тахаллус (керак бўлса яратилади).
   * users ҳужжати йўқ (бундай админ бўлмайди: rol users'дан ўқилади) — `adm_unknown` (телефон барибир ёзилмайди).
   */
  async function aliasOf(actor) {
    if (!isPhoneActor(actor)) return actor;
    const p = phone12(actor) || String(actor).replace(/\D/g, '');
    if (cache.has(p)) return cache.get(p);
    const ref = db.collection('users').doc(p);
    const alias = await db.runTransaction(async (t) => {
      const snap = await t.get(ref);
      if (!snap.exists) return 'adm_unknown';
      const cur = (snap.data() || {}).actorAlias;
      if (typeof cur === 'string' && ALIAS_RE.test(cur)) return cur;
      const key = newAlias();
      t.update(ref, { actorAlias: key });
      return key;
    });
    if (alias !== 'adm_unknown') cache.set(p, alias);
    return alias;
  }

  return { aliasOf, clearCache: () => cache.clear() };
}

/** `getMyActorAlias` — админ веб ўзи ёзадиган актор майдонлари учун (contract §4.5). */
function attachActorAlias(exportsObj, { functions, requireCallerRoles, actorAlias }) {
  exportsObj.getMyActorAlias = functions.https.onCall(async (data, context) => {
    const uid = await requireCallerRoles(context, [...PANEL_ROLES], 'Admin role required');
    const alias = await actorAlias.aliasOf(uid);
    return { ok: true, alias };
  });
}

module.exports = { createActorAlias, attachActorAlias, isPhoneActor, ALIAS_RE, ACTOR_FIELDS, PANEL_ROLES };
