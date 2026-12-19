'use strict';

/**
 * Шаҳарлараро қатнов — ЁШ ОРАЛИҒИ (эга 2026-12-19: «ёшни кўрсатиш қолсин»).
 *
 * Аниқ ёш ёки туғилган сана рейс ҳужжатига ЁЗИЛМАЙДИ (CLAUDE.md 40-банд) — фақат оралиқ ва фақат
 * РОЗИЛИК берган фойдаланувчиники (`users/{uid}.showAgeRange === true`).
 *
 * Оралиқлар (PROPOSED, эгага кўрсатилади): 18-24 · 25-34 · 35-44 · 45-54 · 55+.
 * 18 дан кичик, сана йўқ/нотўғри ёки ёш > 120 → оралиқ йўқ (кўрсатилмайди).
 *
 * ЯГОНА РЎЙХАТ — уч нусха БИР ХИЛ бўлиши шарт (тестлар бир хил чегараларни текширади):
 *   илова  lib/core/utils/ride_age_range.dart (`RideAgeRange`)
 *   сервер шу файл
 *   rules  firestore.rules `rideAgeRanges()`
 *
 * Ёзувчилар:
 *   - `intercityCreateBooking` (index.js): бронь эгасининг оралиғини СЕРВЕР `users/{caller}` дан ўқийди
 *     (клиент юборган `userBirthDate` ишлатилмайди, 18-банд) → `intercity_bookings.userAgeRange`.
 *   - `updateDriverGenderStats` (index.js): pending+confirmed бронлардан ТЎЛИҚ ҚАЙТА САНАЙДИ →
 *     `intercity_drivers.passengerAgeRanges` (maleCount/femaleCount билан бир `update`да). Қайта санаш —
 *     retry икки марта санамайди (21-банд).
 * Туғилган сана парсери ва Тошкент бўйича ёш — `incentives.parseBirthDate` / `ageAt` (илова `parseBirthDate`
 * билан бир хил форматлар: `YYYY-MM-DD` ёки `D.M.YYYY`).
 */

const incentives = require('./incentives');

/** Оралиқ калитлари (тартиб — кўрсатиш тартиби). */
const AGE_RANGES = Object.freeze(['18-24', '25-34', '35-44', '45-54', '55+']);

const MIN_AGE = 18;
const MAX_AGE = 120;

/** Тўлиқ ёш → оралиқ калити ёки null. */
function ageRangeOf(age) {
  if (!Number.isInteger(age) || age < MIN_AGE || age > MAX_AGE) return null;
  if (age <= 24) return '18-24';
  if (age <= 34) return '25-34';
  if (age <= 44) return '35-44';
  if (age <= 54) return '45-54';
  return '55+';
}

/** Туғилган сана (илова форматлари) → оралиқ ёки null. Ёш Тошкент куни бўйича. */
function ageRangeFromBirthDate(birthDate, nowMs = Date.now()) {
  const born = incentives.parseBirthDate(birthDate);
  if (!born) return null;
  return ageRangeOf(incentives.ageAt(born, nowMs));
}

/**
 * `users/{uid}` ҳужжати → кўрсатиладиган оралиқ ёки null.
 * Розилик ФАҚАТ `showAgeRange === true` (йўқ/false/бошқа тур — кўрсатилмайди).
 */
function consentedAgeRange(userData, nowMs = Date.now()) {
  const u = userData || {};
  if (u.showAgeRange !== true) return null;
  return ageRangeFromBirthDate(u.birthDate, nowMs);
}

/** Сақланган қиймат ҳақиқий оралиқ калитими (эски/бузилган ҳужжатлардан ҳимоя). */
function isAgeRange(v) {
  return typeof v === 'string' && AGE_RANGES.includes(v);
}

/**
 * Фаол бронлар → `{оралиқ: сон}`. Ҳар бронь = 1 киши: фақат бронь эгасининг ёши маълум
 * (ҳамроҳлар ёши номаълум — уларни шу оралиқ деб санаш нотўғри бўларди). Оралиғи йўқ бронь санамайди.
 * Бўш объект — кўрсатиладиган ҳеч ким йўқ.
 */
function aggregatePassengerAgeRanges(bookings) {
  const out = {};
  for (const b of bookings || []) {
    const r = b && b.userAgeRange;
    if (!isAgeRange(r)) continue;
    out[r] = (out[r] || 0) + 1;
  }
  return out;
}

/**
 * Бронь эгасининг розилик берилган оралиғи — `users/{998…}`, бўлмаса 9 хонали мерос ҳужжати.
 * Хато бўлса null (бронь шу сабабли ЙИҚИЛМАЙДИ — фақат кўрсатиш маълумоти).
 */
async function readConsentedAgeRange(db, phoneDigits, nowMs = Date.now()) {
  const d = String(phoneDigits || '').replace(/\D/g, '');
  if (d.length < 9) return null;
  const canon = d.length === 9 ? `998${d}` : d;
  const forms = /^998\d{9}$/.test(canon) ? [canon, canon.slice(3)] : [canon];
  try {
    for (const id of forms) {
      const snap = await db.collection('users').doc(id).get();
      if (!snap.exists) continue;
      return consentedAgeRange(snap.data(), nowMs);
    }
  } catch (e) {
    console.warn(JSON.stringify({
      action: 'readConsentedAgeRange', result: 'error', errorCode: 'AGE_RANGE_READ_FAILED',
      message: String((e && e.message) || e).slice(0, 200),
    }));
  }
  return null;
}

module.exports = {
  AGE_RANGES, MIN_AGE, MAX_AGE,
  ageRangeOf, ageRangeFromBirthDate, consentedAgeRange, isAgeRange,
  aggregatePassengerAgeRanges, readConsentedAgeRange,
};
