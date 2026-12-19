'use strict';

/**
 * Шаҳарлараро қатнов — АНИҚ ЁШ (бутун йил). Эга 2026-12-19: «фойдаланувчиларнинг аниқ ёши кўрсатилсин —
 * бу мени талабим» (аввалги оралиқ варианти бекор, ҳали deploy қилинмаган эди).
 *
 * Фақат РОЗИЛИК берган фойдаланувчиники (`users/{uid}.showAge === true`). Туғилган сана рейс ва бронь
 * ҳужжатига ЁЗИЛМАЙДИ (CLAUDE.md 40-банд) — фақат ҳисобланган ёш (йил).
 * 18 дан кичик, сана йўқ/нотўғри ёки ёш > 99 → кўрсатилмайди.
 *
 * ЯГОНА ЧЕГАРА — уч нусха БИР ХИЛ (тестлар бир хил чегараларни текширади):
 *   илова  lib/core/utils/ride_age.dart (`RideAge`)
 *   сервер шу файл
 *   rules  firestore.rules `rideAgeOk()` (18..99)
 *
 * Ёзувчилар:
 *   - `intercityCreateBooking` (index.js): бронь эгасининг ёшини СЕРВЕР `users/{caller}` дан ҳисоблайди
 *     (клиент юборган `userBirthDate` ишлатилмайди, 18-банд) → `intercity_bookings.userAge`.
 *   - `updateDriverGenderStats` (index.js): pending+confirmed бронлардан ТЎЛИҚ ҚАЙТА САНАЙДИ →
 *     `intercity_drivers.passengerAges` (ўсиш тартибида, maleCount/femaleCount билан бир `update`да).
 *     Қайта санаш — retry икки марта санамайди (21-банд). Кўп ўринли бронь = 1 киши (фақат бронь эгасининг
 *     ёши маълум; эга эътироз билдирмади 2026-12-19).
 * Сана парсери ва Тошкент бўйича ёш — `incentives.parseBirthDate` / `ageAt` (илова `parseBirthDate`
 * билан бир хил форматлар: `YYYY-MM-DD` ёки `D.M.YYYY`).
 */

const incentives = require('./incentives');

const MIN_AGE = 18;
const MAX_AGE = 99;
/** `users/{uid}` даги розилик майдони. */
const CONSENT_FIELD = 'showAge';

/** Кўрсатиладиган ёшми (бутун, 18..99). */
function isShownAge(v) {
  return Number.isInteger(v) && v >= MIN_AGE && v <= MAX_AGE;
}

/** Туғилган сана (илова форматлари) → кўрсатиладиган ёш ёки null. Ёш Тошкент куни бўйича. */
function shownAgeFromBirthDate(birthDate, nowMs = Date.now()) {
  const born = incentives.parseBirthDate(birthDate);
  if (!born) return null;
  const age = incentives.ageAt(born, nowMs);
  return isShownAge(age) ? age : null;
}

/**
 * `users/{uid}` ҳужжати → кўрсатиладиган ёш ёки null.
 * Розилик ФАҚАТ `showAge === true` (йўқ/false/бошқа тур — кўрсатилмайди).
 */
function consentedAge(userData, nowMs = Date.now()) {
  const u = userData || {};
  if (u[CONSENT_FIELD] !== true) return null;
  return shownAgeFromBirthDate(u.birthDate, nowMs);
}

/**
 * Фаол бронлар → ёшлар рўйхати (ўсиш тартибида). Ҳар бронь = 1 киши. `userAge` йўқ/нотўғри бронь
 * (эски бронь, розиликсиз) санамайди. Бўш рўйхат — кўрсатиладиган ҳеч ким йўқ.
 */
function aggregatePassengerAges(bookings) {
  const out = [];
  for (const b of bookings || []) {
    const a = b && b.userAge;
    if (isShownAge(a)) out.push(a);
  }
  return out.sort((x, y) => x - y);
}

/**
 * Бронь эгасининг розилик берилган ёши — `users/{998…}`, бўлмаса 9 хонали мерос ҳужжати.
 * Хато бўлса null (бронь шу сабабли ЙИҚИЛМАЙДИ — фақат кўрсатиш маълумоти).
 */
async function readConsentedAge(db, phoneDigits, nowMs = Date.now()) {
  const d = String(phoneDigits || '').replace(/\D/g, '');
  if (d.length < 9) return null;
  const canon = d.length === 9 ? `998${d}` : d;
  const forms = /^998\d{9}$/.test(canon) ? [canon, canon.slice(3)] : [canon];
  try {
    for (const id of forms) {
      const snap = await db.collection('users').doc(id).get();
      if (!snap.exists) continue;
      return consentedAge(snap.data(), nowMs);
    }
  } catch (e) {
    console.warn(JSON.stringify({
      action: 'readConsentedAge', result: 'error', errorCode: 'AGE_READ_FAILED',
      message: String((e && e.message) || e).slice(0, 200),
    }));
  }
  return null;
}

module.exports = {
  MIN_AGE, MAX_AGE, CONSENT_FIELD,
  isShownAge, shownAgeFromBirthDate, consentedAge, aggregatePassengerAges, readConsentedAge,
};
