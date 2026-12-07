'use strict';

/**
 * АНАЛИТИКАГА КИРИШ ҲУҚУҚИ.
 *
 * Аналитика ҳужжатларида агрегат рақамлар бор, лекин улар орасида
 * бизнес учун сезгир маълумот ҳам бор (мос таклифчилар сони, рад
 * этиш сабаблари). Шунинг учун фақат админ.
 *
 * Шахсни аниқлаш — репонинг модели бўйича: `token.phone_number` →
 * рақамлар → `users/{id}.role`. `request.auth.uid` ИШЛАТИЛМАЙДИ
 * (Т-2 — концепциядаги асосий тузатиш).
 *
 * `functions/index.js:1850` даги `assertAdmin` билан бир хил
 * мантиқ, лекин ядро codebase'ида мустақил нусха: деплой пайтида
 * ҳар codebase фақат ўз папкасини юклайди.
 */

const { callerIdFrom, candidateIdsFor } = require('../core/ids');

/**
 * Админ ҳисобланадиган роллар — `functions/index.js` `assertAdmin` билан бир хил.
 * dispatcher ЭМАС (эга 2026-12-07, диспетчер доираси «A»: фақат буюртма ва курьер).
 */
const ADMIN_ROLES = new Set(['admin', 'superadmin']);

/** Курьер амаллари (курьер capability, курьер тасдиқлаш режими) — + dispatcher (эга 2026-12-07, вариант A). */
const OPS_ROLES = new Set(['admin', 'superadmin', 'dispatcher']);

function fail(code, message) {
  const e = new Error(message);
  e.code = code;
  e.httpErrorCode = code;
  return e;
}

/**
 * Pul oqimiga ta'sir qiluvchi admin amallari (yo'qolgan posilka, D1 2026-10-16)
 * uchun TORROQ ro'yxat: `dispatcher` KIRMAYDI (ega qarori 6-band: faqat
 * admin/superadmin). `functions/index.js`dagi `requireCallerRoles(['admin',
 * 'superadmin'])` bilan bir xil.
 */
const STRICT_ADMIN_ROLES = new Set(['admin', 'superadmin']);

/**
 * Чақирувчи берилган роллардан биридами.
 *
 * @returns {Promise<string>} канон ID
 */
async function assertRole(db, context, roles) {
  const callerId = callerIdFrom(context);
  if (!callerId) {
    throw fail('unauthenticated', 'Telefon bilan kirish talab qilinadi');
  }

  // 9 ва 12 хонали иккита шакл — эски ҳужжатлар учун (strangler). Рол — БИРИНЧИ мавжуд ҳужжатдан
  // (канон 998… олдин; `functions/index.js` `findUserDocByPhone` билан бир хил). Аввал иккала ҳужжат ҳам
  // қаралиб, исталганидаги рол қабул қилинарди: канон ҳужжатда `user` бўлса ҳам эски 9 хонали ҳужжатда
  // қолиб кетган `admin` ҳуқуқ берарди (эга 2026-12-07, «эски ҳужжат роли» тешиги).
  for (const id of candidateIdsFor(callerId)) {
    let snap;
    try {
      snap = await db.collection('users').doc(id).get();
    } catch (e) {
      console.error(`rol o'qilmadi (${id}): ${e.message}`);
      break; // o'qilmadi — keyingi (eski) hujjatga o'tib rol izlamaymiz
    }
    if (!snap.exists) continue;
    const role = (snap.data() || {}).role || 'user';
    if (roles.has(role)) return callerId;
    break;
  }

  throw fail('permission-denied', 'Ruxsat yo\'q');
}

/** Чақирувчи админми (admin / superadmin; dispatcher ЭМАС — 2026-12-07). */
function assertAnalyticsAdmin(db, context) {
  return assertRole(db, context, ADMIN_ROLES);
}

/** Курьер амали: admin / superadmin / dispatcher (эга 2026-12-07, вариант A). */
function assertOpsAdmin(db, context) {
  return assertRole(db, context, OPS_ROLES);
}

/**
 * ЯДРО КАЛИТИНИ ЎЗГАРТИРУВЧИ рол: фақат admin / superadmin.
 * Ҳудудни ёқиш/ўчириш — муҳим амал (41-банд). (2026-12-07 дан dispatcher ўқий ҳам олмайди — вариант A.)
 */
const CORE_CONFIG_WRITE_ROLES = new Set(['admin', 'superadmin']);
function assertCoreConfigAdmin(db, context) {
  return assertRole(db, context, CORE_CONFIG_WRITE_ROLES);
}

/** Faqat admin/superadmin (dispatcher EMAS). @returns {Promise<string>} kanon ID */
function assertStrictAdmin(db, context) {
  return assertRole(db, context, STRICT_ADMIN_ROLES);
}

module.exports = {
  ADMIN_ROLES, OPS_ROLES, CORE_CONFIG_WRITE_ROLES, STRICT_ADMIN_ROLES,
  assertAnalyticsAdmin, assertOpsAdmin, assertCoreConfigAdmin, assertStrictAdmin,
};
