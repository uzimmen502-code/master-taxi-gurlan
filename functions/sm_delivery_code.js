'use strict';
/**
 * AVA Супермаркет — топшириш коди (эга 2026-12-03: «Буюртма коди тасдиқлансин»). Соф функциялар.
 *
 * Мавжуд дизайн қайта ишлатилди (4-банд): Улгуржи «ўзим етказаман» коди (functions_demand/core/logistics.js
 * deliveryCodeFor / verifyDeliveryCode / registerFailedCodeAttempt) — HMAC'дан 6 рақам, доимий вақтли солиштириш,
 * 5 хато → 15 дақиқа қулф. Бу кодлар базаси `functions/` да йўқ (бошқа codebase) — шу файлга кўчирилди.
 *
 * Сир — `orders/{id}/private/sm_delivery` (rules: private/* — фақат админ; ҳамкор/курьер/харидор ўқимайди).
 * Харидор (ёки совға олувчи — AVA фойдаланувчиси) кодни callable орқали олади; курьер буюртмани якунлашда киритади.
 * Буюртма рақами (№ = id охирги 6 белги) СИР ЭМАС — ҳамкорга кўринади, код сифатида ишлатилмайди.
 */

const crypto = require('crypto');

const DELIVERY_DOC = 'sm_delivery';
const CODE_ATTEMPT_DEFAULTS = Object.freeze({ maxFailed: 5, lockMs: 15 * 60 * 1000 });

function newDeliverySecret() {
  return crypto.randomBytes(16).toString('hex');
}

function sixDigits(hex) {
  const n = parseInt(hex.slice(0, 8), 16) % 1000000;
  return String(n).padStart(6, '0');
}

/** 6 рақамли код (сир + буюртма id'си). */
function deliveryCodeFor(orderId, secret) {
  return sixDigits(crypto.createHmac('sha256', String(secret)).update(`smdelivery:${orderId}`).digest('hex'));
}

function safeEqual(a, b) {
  const x = Buffer.from(String(a || ''));
  const y = Buffer.from(String(b || ''));
  if (x.length !== y.length || x.length === 0) return false;
  return crypto.timingSafeEqual(x, y);
}

/** Киритилган код тўғрими (бўш жой/чизиқчалар олиб ташланади). */
function verifyDeliveryCode(orderId, secret, code) {
  const c = String(code == null ? '' : code).replace(/[\s-]/g, '');
  if (!/^\d{6}$/.test(c) || !secret) return false;
  return safeEqual(c, deliveryCodeFor(orderId, secret));
}

function msOf(v) {
  if (v == null) return 0;
  if (typeof v.toMillis === 'function') return v.toMillis();
  if (v instanceof Date) return v.getTime();
  const n = Number(v);
  return Number.isFinite(n) ? n : 0;
}

/** Қулф қолган миллисекунд (0 — қулф йўқ). */
function codeLockRemainingMs(doc, nowMs) {
  const left = msOf((doc || {}).lockedUntil) - nowMs;
  return left > 0 ? left : 0;
}

/** Хато уринишдан кейинги майдонлар: қулф муддати ўтган бўлса ҳисоб нолдан; лимитда — lockedUntil. */
function registerFailedCodeAttempt(doc, nowMs, limits = CODE_ATTEMPT_DEFAULTS) {
  const prev = doc || {};
  const expired = msOf(prev.lockedUntil) > 0 && codeLockRemainingMs(prev, nowMs) === 0;
  const fails = (expired ? 0 : (Number(prev.fails) || 0)) + 1;
  const locked = fails >= limits.maxFailed;
  return { fails, lastFailAtMs: nowMs, lockedUntil: locked ? new Date(nowMs + limits.lockMs) : null };
}

/**
 * Кодни ким кўра олади (соф): харидор ёки совға олувчи; буюртма бекор/етказилган бўлмаса.
 * canonical — телефонни 998… кўринишга келтирувчи функция.
 */
function codeViewerRole(order, callerUid, canonical) {
  const od = order || {};
  const me = canonical(callerUid);
  if (!me) return null;
  if (canonical(String(od.userPhone || '')) === me) return 'buyer';
  const g = od.gift || {};
  if (g.recipientPhone && canonical(String(g.recipientPhone)) === me) return 'recipient';
  return null;
}

module.exports = {
  DELIVERY_DOC, CODE_ATTEMPT_DEFAULTS,
  newDeliverySecret, deliveryCodeFor, verifyDeliveryCode, codeLockRemainingMs, registerFailedCodeAttempt, codeViewerRole,
};
